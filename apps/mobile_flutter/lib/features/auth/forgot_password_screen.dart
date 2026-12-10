import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_exception.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/constants/api_constants.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';
import '../../shared/widgets/otp_boxes.dart';

/// Réinitialisation de mot de passe — 3 étapes identiques au web :
///  1) email → envoi d'un code OTP (expire 10 min) ;
///  2) saisie du code à 6 chiffres (6 cases séparées + renvoi 60 s) ;
///  3) nouveau mot de passe (min 8, majuscule, chiffre, caractère spécial —
///     jauge de force en direct).
///
/// ⭐ Design 2026-12-10 : héro dégradé navy avec illustration éducative pleine
/// longueur (même charte que la page de connexion), indicateur d'étapes,
/// OTP en 6 cases et retours d'erreur illustrés — professionnelle de bout en
/// bout.
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  ConsumerState<ForgotPasswordScreen> createState() =>
      _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  int _step = 1;
  bool _loading = false;
  bool _resending = false;
  bool _obscure1 = true;
  bool _obscure2 = true;
  String? _error;
  String? _info;
  int _resendCountdown = 0;
  Timer? _resendTimer;

  final TextEditingController _email = TextEditingController();
  final TextEditingController _code = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _confirm = TextEditingController();

  @override
  void dispose() {
    _resendTimer?.cancel();
    _email.dispose();
    _code.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _startResendCountdown() {
    _resendTimer?.cancel();
    setState(() => _resendCountdown = 60);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (Timer t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _resendCountdown = _resendCountdown - 1);
      if (_resendCountdown <= 0) t.cancel();
    });
  }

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
      setState(() =>
          _error = 'Erreur de connexion au serveur. Veuillez réessayer.');
    }
    if (mounted) setState(() => _loading = false);
  }

  void _sendEmail({bool resend = false}) {
    final String email = _email.text.trim();
    if (!resend &&
        !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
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
        _info = 'Un code à 6 chiffres a été envoyé à $email. '
            'Il expire dans 10 minutes.';
      });
      _startResendCountdown();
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

  // ── Force du mot de passe (0-4) — critères du backend ──
  int get _strength {
    final String p = _password.text;
    int s = 0;
    if (p.length >= 8) s++;
    if (RegExp(r'[A-Z]').hasMatch(p)) s++;
    if (RegExp(r'\d').hasMatch(p)) s++;
    if (RegExp(r'[^A-Za-z0-9]').hasMatch(p)) s++;
    return s;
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

                // ── Héro : illustration éducative pleine longueur ──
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
                                    'Mot de passe oublié',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 16.5,
                                      fontWeight: FontWeight.w800,
                                      height: 1.2,
                                    ),
                                  ),
                                  SizedBox(height: 4),
                                  Text(
                                    'Retrouvez l\'accès à votre espace en 3 étapes',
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
                                'Illustration de récupération d\'accès sécurisée',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),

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
                      border: Border.all(
                          color: HelmPalette.navySite.withValues(alpha: 0.10)),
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
                                  color:
                                      HelmPalette.emerald.withValues(alpha: 0.3)),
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
                          const SizedBox(height: 10),
                          // ⭐ OTP 6 cases séparées (même ergonomie que le
                          //    web) + validation auto à la 6e case.
                          OtpCodeBoxes(
                            controller: _code,
                            enabled: !_loading,
                            error: _error != null,
                            onCompleted: (_) => _verifyOtp(),
                          ),
                          const SizedBox(height: 10),
                          // Renvoi du code avec compte à rebours.
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              Text(
                                _resendCountdown > 0
                                    ? 'Code non reçu ? Nouvel envoi dans ${_resendCountdown}s'
                                    : 'Code non reçu ?',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: HelmPalette.graphite500
                                      .withValues(alpha: 0.9),
                                ),
                              ),
                              if (_resendCountdown <= 0) ...<Widget>[
                                const SizedBox(width: 4),
                                TextButton(
                                  onPressed: _resending
                                      ? null
                                      : () => _sendEmail(resend: true),
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6),
                                    minimumSize: const Size(40, 34),
                                  ),
                                  child: _resending
                                      ? const SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2),
                                        )
                                      : const Text(
                                          'Renvoyer un code',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                            color: HelmPalette.navy700,
                                          ),
                                        ),
                                ),
                              ],
                            ],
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
                            obscure: _obscure1,
                            onChanged: (_) => setState(() {}),
                            suffix: IconButton(
                              onPressed: () =>
                                  setState(() => _obscure1 = !_obscure1),
                              icon: Icon(
                                _obscure1
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                                size: 19,
                                color: HelmPalette.graphite500,
                              ),
                            ),
                          ),
                          // Jauge de force — 4 critères du backend.
                          if (_password.text.isNotEmpty) ...<Widget>[
                            const SizedBox(height: 8),
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: LinearProgressIndicator(
                                      value: _strength / 4,
                                      minHeight: 5,
                                      backgroundColor: HelmPalette.mist,
                                      valueColor: AlwaysStoppedAnimation<Color>(
                                        _strength <= 1
                                            ? HelmPalette.crimson500
                                            : _strength == 2
                                                ? HelmPalette.amber
                                                : _strength == 3
                                                    ? HelmPalette.goldSite
                                                    : HelmPalette.emerald,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  _strength <= 1
                                      ? 'Faible'
                                      : _strength == 2
                                          ? 'Moyen'
                                          : _strength == 3
                                              ? 'Bon'
                                              : 'Excellent',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: _strength <= 1
                                        ? HelmPalette.crimson500
                                        : _strength == 2
                                            ? HelmPalette.amber
                                            : _strength == 3
                                                ? HelmPalette.goldSite
                                                : HelmPalette.emerald,
                                  ),
                                ),
                              ],
                            ),
                          ],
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
                            obscure: _obscure2,
                            suffix: IconButton(
                              onPressed: () =>
                                  setState(() => _obscure2 = !_obscure2),
                              icon: Icon(
                                _obscure2
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                                size: 19,
                                color: HelmPalette.graphite500,
                              ),
                            ),
                          ),
                          if (_confirm.text.isNotEmpty &&
                              _confirm.text != _password.text)
                            const Padding(
                              padding: EdgeInsets.only(top: 6),
                              child: Row(
                                children: <Widget>[
                                  Icon(Icons.info_outline,
                                      size: 14,
                                      color: HelmPalette.crimson500),
                                  SizedBox(width: 5),
                                  Text(
                                    'Les mots de passe ne correspondent pas.',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: HelmPalette.crimson600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                        if (_error != null) ...<Widget>[
                          const SizedBox(height: 12),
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
                                    _error!,
                                    style: const TextStyle(
                                        fontSize: 12,
                                        color: HelmPalette.crimson600,
                                        height: 1.35),
                                  ),
                                ),
                              ],
                            ),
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
                              ? () => _sendEmail()
                              : _step == 2
                                  ? _verifyOtp
                                  : _resetPassword,
                          loading: _loading,
                          height: 50,
                        ),
                        if (_step == 2) ...<Widget>[
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            child: TextButton(
                              onPressed: _loading
                                  ? null
                                  : () => setState(() {
                                        _step = 1;
                                        _code.clear();
                                        _info = null;
                                        _error = null;
                                      }),
                              child: const Text(
                                'Modifier mon adresse email',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: HelmPalette.graphite500,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Center(
                  child: Text(
                    'Code de vérification expirant sous 10 minutes — session sécurisée.',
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
    Widget? suffix,
    ValueChanged<String>? onChanged,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      maxLength: maxLength,
      onChanged: onChanged,
      keyboardType: textInputType ??
          (digitsOnly ? TextInputType.number : TextInputType.text),
      decoration: InputDecoration(
        hintText: hint,
        counterText: '',
        prefixIcon: Icon(icon, size: 19, color: HelmPalette.navySite),
        suffixIcon: suffix,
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
          borderSide:
              const BorderSide(color: HelmPalette.navySite, width: 1.7),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      ),
    );
  }
}
