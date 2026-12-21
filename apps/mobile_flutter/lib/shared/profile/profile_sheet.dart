import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/auth/auth_controller.dart';
import '../../core/auth/biometric_auth_service.dart';
import '../../core/auth/role_portal_map.dart';
import '../../core/storage/session_store.dart';
import '../../core/theme/helm_palette.dart';
import '../widgets/helm_widgets.dart';
import '../widgets/otp_boxes.dart';

/// Feuille « Mon profil » — transposée du `ProfileDialog` web :
///   GET    /users/me/profile   → profil (photo, téléphone, avatar RH)
///   POST   /users/me/avatar    → upload photo personnelle (multipart)
///   DELETE /users/me/avatar    → suppression photo
///   POST   /auth/request-password-change → code OTP 6 chiffres par email
///   POST   /auth/reset-password { email, code, newPassword }
/// Ouverte depuis les tiroirs des shells école / enseignant / parent.
Future<void> showProfileSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(HelmRadius.sheet)),
    ),
    builder: (BuildContext ctx) => const _ProfileSheet(),
  );
}

class _ProfileSheet extends ConsumerStatefulWidget {
  const _ProfileSheet();

  @override
  ConsumerState<_ProfileSheet> createState() => _ProfileSheetState();
}

class _ProfileSheetState extends ConsumerState<_ProfileSheet> {
  Map<String, dynamic>? _profile;
  bool _loading = true;
  bool _uploading = false;
  bool _otpSending = false;
  bool _changingPassword = false;
  final TextEditingController _codeCtrl = TextEditingController();
  final TextEditingController _pwdCtrl = TextEditingController();
  final TextEditingController _pwd2Ctrl = TextEditingController();
  String? _pwdEmail;
  bool _otpSent = false;
  bool _obscurePwd = true;
  bool _obscurePwd2 = true;

  // ── ⭐ 2026-12-19 — CONNEXION BIOMÉTRIQUE (section Sécurité) ──
  bool _biomEnabled = false;
  bool _biomAvailable = false; // matériel présent + empreinte/visage enregistré
  BiometricKind _biomKind = BiometricKind.unknown;
  bool _biomBusy = false;

  // Force du nouveau mot de passe (0-4) — mêmes critères que le backend
  // (8 caractères, majuscule, chiffre, caractère spécial).
  int get _pwdStrength {
    final String p = _pwdCtrl.text;
    int s = 0;
    if (p.length >= 8) s++;
    if (RegExp(r'[A-Z]').hasMatch(p)) s++;
    if (RegExp(r'\d').hasMatch(p)) s++;
    if (RegExp(r'[^A-Za-z0-9]').hasMatch(p)) s++;
    return s;
  }

  @override
  void initState() {
    super.initState();
    _load();
    _loadBiometricState();
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _pwdCtrl.dispose();
    _pwd2Ctrl.dispose();
    super.dispose();
  }

  // ── ⭐ 2026-12-19 — CONNEXION BIOMÉTRIQUE (section Sécurité) ──────────
  Future<void> _loadBiometricState() async {
    final SessionStore store = ref.read(sessionStoreProvider);
    final BiometricAuthService bio = ref.read(biometricServiceProvider);
    final bool available = await bio.canUse() && await bio.hasEnrolledBiometrics();
    final bool enabled = available && await store.biometricEnabled();
    final BiometricKind kind = await bio.kind();
    if (!mounted) return;
    setState(() {
      _biomAvailable = available;
      _biomEnabled = enabled;
      _biomKind = kind;
    });
  }

  /// Toggle de la section Sécurité : OFF → confirmation puis effacement des
  /// identifiants chiffrés ; ON → mot de passe confirmé par l'utilisateur +
  /// vérification biométrique réelle avant chiffrement.
  Future<void> _toggleBiometric(bool on) async {
    if (_biomBusy) return;
    final SessionStore store = ref.read(sessionStoreProvider);
    if (!on) {
      final bool? confirmed = await showDialog<bool>(
        context: context,
        builder: (BuildContext ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16)),
          title: const Text('Désactiver la connexion biométrique ?',
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
          content: const Text(
            'Les identifiants mémorisés sur cet appareil seront supprimés. '
            'La prochaine connexion exigera vos identifiants complets.',
            style: TextStyle(fontSize: 12.5, height: 1.45),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Annuler'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFB91C1C)),
              child: const Text('Désactiver',
                  style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      setState(() => _biomBusy = true);
      await store.clearBiometricCredentials();
      if (!mounted) return;
      setState(() {
        _biomEnabled = false;
        _biomBusy = false;
      });
      _toast('Connexion biométrique désactivée.');
      return;
    }
    // Activation depuis le profil — même mécanique que la première
    // connexion : mot de passe de VOTRE compte + vérification biométrique.
    final TextEditingController pwdCtrl = TextEditingController();
    bool obscure = true;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setD) =>
            AlertDialog(
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16)),
          title: const Text('Activer la connexion biométrique',
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'Confirmez le mot de passe de votre compte actuel — il sera '
                'chiffré dans le coffre de cet appareil et débloqué '
                'uniquement par votre empreinte ou votre visage.',
                style: TextStyle(fontSize: 12.5, height: 1.45),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: pwdCtrl,
                obscureText: obscure,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: 'Mot de passe actuel',
                  suffixIcon: IconButton(
                    onPressed: () => setD(() => obscure = !obscure),
                    icon: Icon(
                      obscure
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 19,
                    ),
                  ),
                ),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Annuler'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Continuer',
                  style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ],
        ),
      ),
    );
    final String password = pwdCtrl.text; // capturé AVANT dispose()
    pwdCtrl.dispose();
    if (ok != true || !mounted) return;
    await _enableBiometricFromProfile(password);
  }

  /// Vérification biométrique puis chiffrement des identifiants résolus
  /// depuis la session en cours (identifiant mémorisé + portail + tenant).
  Future<void> _enableBiometricFromProfile(String password) async {
    final SessionStore store = ref.read(sessionStoreProvider);
    final BiometricAuthService bio = ref.read(biometricServiceProvider);
    setState(() => _biomBusy = true);
    // ⭐ 2026-12-21 — erreur local_auth traduite (famille « erreur de PIN ») ;
    //    l'annulation (error = null) reste silencieuse.
    final ({bool ok, String? error}) res = await bio.authenticateWithMessage(
        'Confirmez votre ${biometricLabel(_biomKind)} pour activer la connexion biométrique.');
    if (!res.ok || !mounted) {
      setState(() => _biomBusy = false);
      if (mounted && res.error != null) {
        _toast(res.error!);
      }
      return;
    }
    final String? lastId = await store.readLastEmail();
    final String identifier =
        (lastId != null && lastId.isNotEmpty) ? lastId : (ref.read(authControllerProvider).user?.email ?? '');
    final String portal = await store.readPortalType() ?? 'SCHOOL';
    final String tenant = (await store.readTenant())?.id ?? '';
    if (identifier.isEmpty || password.isEmpty) {
      // Impossible de chiffrer des identifiants complets — l'utilisateur
      // réessaiera à la prochaine connexion manuelle (proposition auto).
      setState(() => _biomBusy = false);
      _toast('Activation impossible ici — connectez-vous une fois avec vos '
          'identifiants pour activer la biométrie.');
      return;
    }
    await store.saveBiometricCredentials(
      identifier: identifier,
      password: password,
      tenantId: tenant,
      portalType: portal,
    );
    await store.setBiometricDeclined(false);
    if (!mounted) return;
    setState(() {
      _biomEnabled = true;
      _biomBusy = false;
    });
    _toast('Connexion biométrique activée — prochaine connexion sans mot de passe.');
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final Dio dio = ref.read(apiClientProvider).dio;
      final Response<dynamic> res = await dio.get<dynamic>('/users/me/profile');
      final dynamic d = res.data;
      if (!mounted) return;
      setState(() {
        _profile =
            d is Map<String, dynamic> ? d : (d?['profile'] as Map<String, dynamic>?);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  String? _avatarUrl() {
    final Map<String, dynamic>? p = _profile;
    if (p == null) return null;
    final String personal = p['avatarUrl']?.toString() ?? '';
    if (personal.isNotEmpty) return personal;
    final String hr = p['hrPhotoUrl']?.toString() ?? '';
    if (hr.isNotEmpty) return hr;
    return null;
  }

  Future<void> _changeAvatar({required bool remove}) async {
    final Dio dio = ref.read(apiClientProvider).dio;
    setState(() => _uploading = true);
    try {
      if (remove) {
        await dio.delete<dynamic>('/users/me/avatar');
      } else {
        final XFile? picked = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          maxWidth: 1024,
          maxHeight: 1024,
          imageQuality: 85,
        );
        if (picked == null) {
          setState(() => _uploading = false);
          return;
        }
        final FormData form = FormData.fromMap(<String, dynamic>{
          'file': await MultipartFile.fromFile(picked.path,
              filename: picked.name),
        });
        await dio.post<dynamic>('/users/me/avatar', data: form);
      }
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Photo non enregistrée : ${e.toString().split(':').last.trim()}'),
        backgroundColor: HelmPalette.crimson600,
      ));
    }
    if (mounted) setState(() => _uploading = false);
  }

  Future<void> _requestOtp() async {
    setState(() => _otpSending = true);
    try {
      final Dio dio = ref.read(apiClientProvider).dio;
      final Response<dynamic> res =
          await dio.post<dynamic>('/auth/request-password-change');
      final dynamic d = res.data;
      if (!mounted) return;
      final String? email =
          d is Map<String, dynamic> ? d['email']?.toString() : null;
      setState(() {
        _otpSent = true;
        _pwdEmail = email ??
            ref.read(authControllerProvider).user?.email ??
            _profile?['email']?.toString();
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            "Un code à 6 chiffres vient d'être envoyé sur votre adresse e-mail."),
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            "Envoi du code impossible : ${e.toString().split(':').last.trim()}"),
        backgroundColor: HelmPalette.crimson600,
      ));
    }
    if (mounted) setState(() => _otpSending = false);
  }

  Future<void> _confirmPassword() async {
    final String code = _codeCtrl.text.trim();
    final String pwd = _pwdCtrl.text;
    final String pwd2 = _pwd2Ctrl.text;
    if (code.length < 6) {
      _toast('Saisissez le code à 6 chiffres reçu par e-mail.');
      return;
    }
    if (pwd.length < 8) {
      _toast('Le nouveau mot de passe doit contenir au moins 8 caractères.');
      return;
    }
    if (pwd != pwd2) {
      _toast('Les deux mots de passe ne correspondent pas.');
      return;
    }
    setState(() => _changingPassword = true);
    try {
      final Dio dio = ref.read(apiClientProvider).dio;
      await dio.post<dynamic>('/auth/reset-password', data: <String, dynamic>{
        'email': _pwdEmail,
        'code': code,
        'newPassword': pwd,
      });
      if (!mounted) return;
      setState(() {
        _otpSent = false;
        _codeCtrl.clear();
        _pwdCtrl.clear();
        _pwd2Ctrl.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'Mot de passe modifié. Reconnectez-vous sur vos autres appareils.'),
      ));
      // ⭐ 2026-12-19 — identifiants biométriques désormais OBSOLÈTES (le
      //    mot de passe stocké ne correspond plus) → purge immédiate pour
      //    éviter un déverrouillage en boucle échouée. Nouvelle proposition
      //    d'activation à la prochaine connexion manuelle réussie.
      //    (Purge APRÈS le snackbar — aucun usage de context après l'await.)
      try {
        await ref.read(sessionStoreProvider).clearBiometricCredentials();
        _biomEnabled = false;
      } catch (_) {
        // best-effort
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            "Changement refusé : ${e.toString().split(':').last.trim()}"),
        backgroundColor: HelmPalette.crimson600,
      ));
    }
    if (mounted) setState(() => _changingPassword = false);
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final AuthState auth = ref.watch(authControllerProvider);
    // ⭐ fix modale (P2) : champs texte présents → le sheet doit se réduire
    //    quand le clavier s'ouvre (padding viewInsets) et la hauteur fixe
    //    est amputée de l'inset pour éviter tout débordement.
    final double viewInset = MediaQuery.of(context).viewInsets.bottom;
    final double maxHeight = MediaQuery.of(context).size.height * 0.82;
    return Padding(
      padding: EdgeInsets.only(bottom: viewInset),
      child: SizedBox(
      height: math.max(220.0, maxHeight - viewInset),
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
            child: Row(
              children: <Widget>[
                const Icon(Icons.person_outline,
                    size: 20, color: HelmPalette.navy700),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Mon profil',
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
            child: _loading
                ? ListView(
                    padding: const EdgeInsets.all(18),
                    children: const <Widget>[
                      ShimmerBox(height: 120, radius: 16),
                      SizedBox(height: 14),
                      ShimmerBox(height: 48, radius: 12),
                      SizedBox(height: 10),
                      ShimmerBox(height: 48, radius: 12),
                    ],
                  )
                : ListView(
                    padding: const EdgeInsets.all(18),
                    children: <Widget>[
                      Center(
                        child: Stack(
                          children: <Widget>[
                            Container(
                              width: 92,
                              height: 92,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: HelmPalette.goldSite.withValues(alpha: 0.6),
                                  width: 2,
                                ),
                              ),
                              child: ClipOval(
                                child: _avatarUrl() != null
                                    ? Image.network(
                                        _avatarUrl()!,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) =>
                                            _initialsAvatar(auth),
                                        loadingBuilder:
                                            (BuildContext c, Widget child,
                                                ImageChunkEvent? p) =>
                                        p == null
                                            ? child
                                            : _initialsAvatar(auth),
                                      )
                                    : _initialsAvatar(auth),
                              ),
                            ),
                            Positioned(
                              right: 0,
                              bottom: 0,
                              child: InkWell(
                                onTap: _uploading
                                    ? null
                                    : () => _changeAvatar(remove: false),
                                child: Container(
                                  width: 30,
                                  height: 30,
                                  decoration: const BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: HelmPalette.brandGradient,
                                  ),
                                  child: _uploading
                                      ? const Padding(
                                          padding: EdgeInsets.all(7),
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            valueColor:
                                                AlwaysStoppedAnimation<Color>(
                                                    Colors.white),
                                          ),
                                        )
                                      : const Icon(Icons.photo_camera,
                                          size: 15, color: Colors.white),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_avatarUrl() != null) ...<Widget>[
                        const SizedBox(height: 8),
                        Center(
                          child: TextButton(
                            onPressed: _uploading
                                ? null
                                : () => _changeAvatar(remove: true),
                            child: const Text(
                              'Supprimer ma photo',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: HelmPalette.crimson500,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      _InfoRow(
                          label: 'Nom complet',
                          value: auth.user?.fullName ?? '—'),
                      _InfoRow(
                          label: 'Rôle',
                          value: roleDisplayLabel(auth.user?.role ?? '')),
                      _InfoRow(
                          label: 'E-mail',
                          value: _profile?['email']?.toString() ??
                              auth.user?.email ??
                              '—'),
                      if (_profile?['phone'] != null &&
                          _profile!['phone'].toString().isNotEmpty)
                        _InfoRow(
                            label: 'Téléphone',
                            value: _profile!['phone'].toString()),
                      _InfoRow(
                          label: 'Établissement',
                          value: auth.tenant?.name ?? '—'),
                      const SizedBox(height: 20),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: HelmPalette.mist,
                          borderRadius: BorderRadius.circular(HelmRadius.card),
                          border:
                              Border.all(color: HelmPalette.borderLight),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const Text(
                              'Sécurité',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.navy900,
                              ),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              "Changer mon mot de passe (code de confirmation envoyé sur mon e-mail) — même procédure que sur la version web.",
                              style: TextStyle(
                                fontSize: 11.5,
                                height: 1.45,
                                color: HelmPalette.graphite500,
                              ),
                            ),
                            const SizedBox(height: 12),
                            GradientButton(
                              label: _otpSent
                                  ? 'Renvoyer le code'
                                  : 'Envoyer le code de confirmation',
                              icon: Icons.mark_email_read_outlined,
                              loading: _otpSending,
                              onPressed: _requestOtp,
                              height: 44,
                            ),
                            if (_otpSent) ...<Widget>[
                              const SizedBox(height: 12),
                              const Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  'Code reçu par e-mail',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: HelmPalette.graphite700,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              // ⭐ OTP 6 cases séparées — même ergonomie que
                              //    le mot de passe oublié et la 2FA.
                              OtpCodeBoxes(
                                controller: _codeCtrl,
                                enabled: !_changingPassword,
                                autofocus: false,
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _pwdCtrl,
                                obscureText: _obscurePwd,
                                onChanged: (_) => setState(() {}),
                                decoration: InputDecoration(
                                  labelText: 'Nouveau mot de passe',
                                  prefixIcon: const Icon(Icons.lock_outline,
                                      size: 18),
                                  suffixIcon: IconButton(
                                    onPressed: () => setState(
                                        () => _obscurePwd = !_obscurePwd),
                                    icon: Icon(
                                      _obscurePwd
                                          ? Icons.visibility_off_outlined
                                          : Icons.visibility_outlined,
                                      size: 18,
                                    ),
                                  ),
                                ),
                              ),
                              // Jauge de force — critères backend en direct.
                              if (_pwdCtrl.text.isNotEmpty) ...<Widget>[
                                const SizedBox(height: 8),
                                Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(4),
                                        child: LinearProgressIndicator(
                                          value: _pwdStrength / 4,
                                          minHeight: 5,
                                          backgroundColor: HelmPalette.mist,
                                          valueColor:
                                              AlwaysStoppedAnimation<Color>(
                                            _pwdStrength <= 1
                                                ? HelmPalette.crimson500
                                                : _pwdStrength == 2
                                                    ? HelmPalette.amber
                                                    : _pwdStrength == 3
                                                        ? HelmPalette.goldSite
                                                        : HelmPalette.emerald,
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      _pwdStrength <= 1
                                          ? 'Faible'
                                          : _pwdStrength == 2
                                              ? 'Moyen'
                                              : _pwdStrength == 3
                                                  ? 'Bon'
                                                  : 'Excellent',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: _pwdStrength <= 1
                                            ? HelmPalette.crimson500
                                            : _pwdStrength == 2
                                                ? HelmPalette.amber
                                                : _pwdStrength == 3
                                                    ? HelmPalette.goldSite
                                                    : HelmPalette.emerald,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                              const SizedBox(height: 10),
                              TextField(
                                controller: _pwd2Ctrl,
                                obscureText: _obscurePwd2,
                                decoration: InputDecoration(
                                  labelText:
                                      'Confirmer le nouveau mot de passe',
                                  prefixIcon: const Icon(Icons.lock, size: 18),
                                  suffixIcon: IconButton(
                                    onPressed: () => setState(
                                        () => _obscurePwd2 = !_obscurePwd2),
                                    icon: Icon(
                                      _obscurePwd2
                                          ? Icons.visibility_off_outlined
                                          : Icons.visibility_outlined,
                                      size: 18,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 12),
                              GradientButton(
                                label:
                                    'Enregistrer le nouveau mot de passe',
                                icon: Icons.check_circle_outline,
                                loading: _changingPassword,
                                onPressed: _confirmPassword,
                                height: 44,
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),

                      // ── ⭐ 2026-12-19 — SÉCURITÉ : CONNEXION
                      //    BIOMÉTRIQUE (empreinte / visage sur cet
                      //    appareil) — même mécanique que la proposition
                      //    faite à la première connexion réussie. ──
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: HelmPalette.borderLight),
                        ),
                        child: _biomAvailable
                            ? Row(
                                children: <Widget>[
                                  Container(
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(
                                      color: HelmPalette.navySite
                                          .withValues(alpha: 0.08),
                                      borderRadius: BorderRadius.circular(11),
                                    ),
                                    child: Icon(
                                      switch (_biomKind) {
                                        BiometricKind.face =>
                                          Icons.face_outlined,
                                        BiometricKind.iris =>
                                          Icons.visibility_outlined,
                                        _ => Icons.fingerprint,
                                      },
                                      size: 22,
                                      color: HelmPalette.navySite,
                                    ),
                                  ),
                                  const SizedBox(width: 11),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        const Text(
                                          'Connexion biométrique',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w800,
                                            color: HelmPalette.navy900,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          'Déverrouillez l\'application avec votre '
                                              '${biometricLabel(_biomKind)} sur cet '
                                              'appareil — sans ressaisir vos '
                                              'identifiants.',
                                          style: const TextStyle(
                                            fontSize: 10.5,
                                            color: HelmPalette.graphite500,
                                            height: 1.35,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  _biomBusy
                                      ? const SizedBox(
                                          width: 22,
                                          height: 22,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2),
                                        )
                                      : Switch.adaptive(
                                          value: _biomEnabled,
                                          activeColor: const Color(0xFF0F766E),
                                          onChanged: _toggleBiometric,
                                        ),
                                ],
                              )
                            : Row(
                                children: <Widget>[
                                  Container(
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(
                                      color: HelmPalette.graphite500
                                          .withValues(alpha: 0.07),
                                      borderRadius: BorderRadius.circular(11),
                                    ),
                                    child: const Icon(Icons.lock_outline,
                                        size: 20, color: HelmPalette.graphite500),
                                  ),
                                  const SizedBox(width: 11),
                                  const Expanded(
                                    child: Text(
                                      'Biométrie indisponible sur cet appareil '
                                      '(aucune empreinte ou visage enregistré '
                                      'dans les réglages du téléphone).',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: HelmPalette.graphite500,
                                        height: 1.35,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Photo personnelle > photo du dossier RH — même priorité que sur le web.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 10.5,
                          color: HelmPalette.graphite500,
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

  Widget _initialsAvatar(AuthState auth) {
    return Container(
      color: HelmPalette.navySite.withValues(alpha: 0.08),
      alignment: Alignment.center,
      child: Text(
        auth.user?.initials ?? 'AH',
        style: const TextStyle(
          fontSize: 26,
          fontWeight: FontWeight.w800,
          color: HelmPalette.navy700,
        ),
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                color: HelmPalette.graphite500.withValues(alpha: 0.95),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: HelmPalette.navy900,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
