import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api/api_client.dart';
import '../../core/auth/auth_controller.dart';
import '../../core/models/models.dart';
import '../../core/storage/session_store.dart';
import '../../core/theme/helm_palette.dart';
import '../../shared/widgets/helm_widgets.dart';

/// ⭐ 2026-12-12 — PORTAIL PUBLIC — PRÉ-INSCRIPTION COMPLÈTE (réalignement
///    web, retour direction : « le portail public ne correspond pas du tout
///    à ce qu'on a au niveau de la version web, il faut aligner ça »).
///
///    Réplique mobile du wizard PUBLIC de `LoginPage.tsx` (web) — mêmes
///    étapes, mêmes champs, mêmes endpoints, MÊME payload JSON :
///      GET  /students/admissions-public/school-info/:tenantIdentifier
///           → niveaux (school_levels) + classes de l'école ;
///      GET  /students/admissions-public/school-info/:tenantIdentifier/
///           admission-status → admissions ouvertes / fermées + raison ;
///      POST /students/admissions-public/upload-apply
///           → soumission (data URLs base64 pour les pièces justificatives).
///
///    Étapes (identiques au web) :
///      Étape 1 — Type de candidat (niveaux configurés par l'école + carte
///                « Juste info » parent prospect) + Responsable légal
///                (champs OPTIONNELS, comme le web) ;
///      Étape 2 — Identité de l'enfant + Classe souhaitée + vœux
///                académiques (SAUTÉE pour PROSPECT_PARENT) ;
///      Étape 3 — Pièces justificatives (optionnelles, PDF/JPG/PNG/WebP,
///                max 20 Mo/fichier) + Message → soumission.
///
///    Validation, libellés, ordre des champs et messages d'erreur sont
///    transposés UN POUR UN depuis le web. Aucun bouton transparent :
///    direction artistique solide (CTA dégradés navy→blue, cartes blanches).
class PreInscriptionScreen extends ConsumerStatefulWidget {
  const PreInscriptionScreen({super.key});

  @override
  ConsumerState<PreInscriptionScreen> createState() =>
      _PreInscriptionScreenState();
}

class _PreInscriptionScreenState extends ConsumerState<PreInscriptionScreen> {
  // ── École sélectionnée (étape 1 du flux public) + données école ──
  PublicSchool? _school;
  bool _loadingInfo = true;
  bool _infoFailed = false;
  String? _infoError;

  bool? _admissionsOpen; // null = inconnu (traité comme ouvert, comme le web)
  String? _admissionsReason;
  String? _academicYearName;

  List<_SchoolLevel> _levels = const <_SchoolLevel>[];
  List<_SchoolClass> _classes = const <_SchoolClass>[];

  // ── Wizard ──
  int _step = 1;
  bool _submitting = false;
  bool _submitted = false;
  String? _admissionNumber;
  String? _error;

  // ── Étape 1 : type de candidat + responsable légal ──
  String? _candidateType; // UUID schoolLevel ou 'PROSPECT_PARENT'

  final TextEditingController _parentFirstName = TextEditingController();
  final TextEditingController _parentLastName = TextEditingController();
  final TextEditingController _parentPhone = TextEditingController();
  final TextEditingController _parentEmail = TextEditingController();
  String? _parentRelationship;
  final TextEditingController _parentProfession = TextEditingController();
  final TextEditingController _parentAddress = TextEditingController();

  // ── Étape 2 : identité de l'enfant + vœux académiques ──
  final TextEditingController _childFirstName = TextEditingController();
  final TextEditingController _childLastName = TextEditingController();
  DateTime? _childDob;
  String? _childGender; // 'M' | 'F'
  final TextEditingController _childBirthPlace = TextEditingController();
  final TextEditingController _childNationality = TextEditingController();
  final TextEditingController _childAddress = TextEditingController();
  String? _targetClass; // UUID de la classe
  final TextEditingController _previousSchool = TextEditingController();
  final TextEditingController _previousLevel = TextEditingController();
  final TextEditingController _changeReason = TextEditingController();

  // Contrôleurs du wizard — liste unique pour le disposal.
  List<TextEditingController> get _allControllers => <TextEditingController>[
        _parentFirstName,
        _parentLastName,
        _parentPhone,
        _parentEmail,
        _parentProfession,
        _parentAddress,
        _childFirstName,
        _childLastName,
        _childBirthPlace,
        _childNationality,
        _childAddress,
        _previousSchool,
        _previousLevel,
        _changeReason,
        _message,
      ];

  // ── Étape 3 : pièces justificatives + message ──
  final Map<String, _DocAttachment?> _docs = <String, _DocAttachment?>{
    'birthCertificate': null,
    'idPhoto': null,
    'npi': null,
    'lastReportCard': null,
    'schoolCertificate': null,
  };
  final TextEditingController _message = TextEditingController();

  // ── Identifiant tenant pour les endpoints publics (UUID ou slug — le
  //    backend résout les deux, comme le web). ──
  String get _tenantIdentifier {
    final PublicSchool? s = _school;
    if (s == null) return '';
    if (s.id.isNotEmpty) return s.id;
    return s.effectiveSlug;
  }

  bool get _isProspect => _candidateType == 'PROSPECT_PARENT';

  List<_SchoolClass> get _classesForLevel => _classes
      .where((_SchoolClass c) => c.schoolLevelId == _candidateType)
      .toList();

  String get _targetClassName {
    for (final _SchoolClass c in _classes) {
      if (c.id == _targetClass) return c.name;
    }
    return '';
  }

  @override
  void initState() {
    super.initState();
    _loadSchool();
  }

  @override
  void dispose() {
    for (final TextEditingController c in _allControllers) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadSchool() async {
    final PublicSchool? school =
        await ref.read(sessionStoreProvider).readSelectedSchool();
    if (!mounted) return;
    setState(() => _school = school);
    await _loadSchoolInfo();
  }

  /// Niveaux + classes + statut d'admission — MÊMES endpoints que le web.
  Future<void> _loadSchoolInfo() async {
    final String id = _tenantIdentifier;
    if (id.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loadingInfo = false;
        _infoFailed = false;
      });
      return;
    }
    setState(() {
      _loadingInfo = true;
      _infoFailed = false;
      _infoError = null;
    });
    try {
      final Dio dio = ref.read(apiClientProvider).dio;
      final Response<dynamic> res = await dio.get<dynamic>(
        '/students/admissions-public/school-info/$id',
      );
      final Map<String, dynamic> data =
          res.data is Map<String, dynamic> ? res.data as Map<String, dynamic> : const <String, dynamic>{};
      final List<_SchoolLevel> levels = ((data['schoolLevels'] as List<dynamic>?) ?? const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(_SchoolLevel.fromJson)
          .toList();
      final List<_SchoolClass> classes = ((data['classes'] as List<dynamic>?) ?? const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(_SchoolClass.fromJson)
          .toList();
      if (!mounted) return;
      setState(() {
        _levels = levels;
        _classes = classes;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _infoFailed = true;
        _infoError = e is DioException
            ? (e.response?.data is Map<String, dynamic>
                    ? (e.response!.data as Map<String, dynamic>)['message']?.toString()
                    : null) ??
                'Impossible de charger les informations de l\'établissement.'
            : 'Impossible de charger les informations de l\'établissement.';
      });
    }
    // Statut d'admission — best-effort (échec = traité comme ouvert, web).
    try {
      final Dio dio = ref.read(apiClientProvider).dio;
      final Response<dynamic> res = await dio.get<dynamic>(
        '/students/admissions-public/school-info/$id/admission-status',
      );
      if (res.data is Map<String, dynamic>) {
        final Map<String, dynamic> d = res.data as Map<String, dynamic>;
        if (!mounted) return;
        setState(() {
          _admissionsOpen = d['isOpen'] == true;
          _admissionsReason = d['reason']?.toString();
          _academicYearName = d['academicYearName']?.toString();
        });
      }
    } catch (_) {
      // Statut indisponible : le wizard reste accessible (comportement web).
    }
    if (mounted) setState(() => _loadingInfo = false);
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Validation par étape — transposée de `validatePreEnrollmentStep` web.
  // Étape 1 = type candidat (parent OPTIONNEL) ;
  // Étape 2 = identité enfant + classe souhaitée (sautée pour prospect) ;
  // Étape 3 = aucun champ obligatoire.
  // ─────────────────────────────────────────────────────────────────────────
  String? _validateStep(int step) {
    if (step == 1) {
      if (_candidateType == null) {
        return "Veuillez sélectionner le niveau d'inscription "
            '(Maternelle, Primaire, Secondaire).';
      }
      // Champs parent optionnels (comme le web) — mais si renseignés,
      // formats valides.
      final String phone = _parentPhone.text.trim();
      if (phone.isNotEmpty) {
        final String digits = phone.replaceAll(RegExp(r'[\s\-().]'), '');
        if (!RegExp(r'^(\+229|00229)?\d{8}$').hasMatch(digits)) {
          return 'Numéro de téléphone invalide. Format attendu : '
              '+229 90 00 00 00 ou 8 chiffres.';
        }
      }
      final String email = _parentEmail.text.trim();
      if (email.isNotEmpty &&
          !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
        return "Format d'email invalide.";
      }
      return null;
    }
    if (step == 2 && !_isProspect) {
      if (_childFirstName.text.trim().isEmpty) {
        return "Veuillez saisir le prénom de l'enfant.";
      }
      if (_childLastName.text.trim().isEmpty) {
        return "Veuillez saisir le nom de l'enfant.";
      }
      if (_targetClass == null || _targetClass!.isEmpty) {
        return 'Veuillez sélectionner la classe souhaitée.';
      }
    }
    return null;
  }

  void _next() {
    final String? err = _validateStep(_step);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    setState(() {
      _error = null;
      // ⭐ Même raccourci que le web : PROSPECT_PARENT saute l'étape 2
      //    (pas d'info enfant) → directement Documents & message.
      if (_step == 1 && _isProspect) {
        _step = 3;
      } else {
        _step = _step < 3 ? _step + 1 : 3;
      }
    });
  }

  void _back() {
    setState(() {
      _error = null;
      if (_step == 3 && _isProspect) {
        _step = 1;
      } else if (_step > 1) {
        _step--;
      }
    });
  }

  Future<void> _pickDocument(String key) async {
    try {
      // ⭐ file_picker 13 — API statique, retour non-nullable List<PlatformFile>
      //    (annulation = liste vide) ; taille via lengthSync(), octets via
      //    readAsBytes() (les getters .bytes/.size n'existent plus).
      final List<PlatformFile> result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const <String>['pdf', 'jpg', 'jpeg', 'png', 'webp'],
      );
      if (!mounted) return;
      if (result.isEmpty) return;
      final PlatformFile file = result.single;
      if (file.path == null) return;
      final int? fileSize = file.lengthSync();
      const int maxBytes = 20 * 1024 * 1024; // 20 Mo — même limite que l'API
      if ((fileSize ?? 0) > maxBytes) {
        setState(() => _error =
            'Document trop volumineux (max 20 Mo par fichier) : ${file.name}');
        return;
      }
      final List<int> bytes = await file.readAsBytes();
      final String ext =
          (file.extension ?? '').toLowerCase().replaceAll('jpeg', 'jpg');
      final String mime = switch (ext) {
        'jpg' => 'image/jpeg',
        'png' => 'image/png',
        'webp' => 'image/webp',
        'pdf' => 'application/pdf',
        _ => 'application/octet-stream',
      };
      setState(() {
        _error = null;
        _docs[key] = _DocAttachment(
          fileName: file.name,
          mimeType: mime,
          fileSize: fileSize ?? bytes.length,
          dataUrl: 'data:$mime;base64,${base64Encode(bytes)}',
        );
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = 'Sélection du document impossible. Réessayez.');
    }
  }

  /// Soumission — MÊME payload JSON que le web (`handleSubmitPreEnrollment`).
  Future<void> _submit() async {
    final String? err = _validateStep(3);
    if (err != null) {
      setState(() => _error = err);
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });

    final String parentFirst = _parentFirstName.text.trim();
    final String parentLast = _parentLastName.text.trim();
    final String targetClassName = _targetClassName;
    final String message = <String>[
      if (targetClassName.isNotEmpty) 'Classe souhaitée : $targetClassName',
      if (_message.text.trim().isNotEmpty) _message.text.trim(),
    ].join('\n\n');

    final Map<String, dynamic> payload = <String, dynamic>{
      'tenantId': _tenantIdentifier,
      'candidateType': _candidateType,
      // Élève
      'firstName': _childFirstName.text.trim(),
      'lastName': _childLastName.text.trim(),
      if (_childDob != null)
        'dateOfBirth': DateFormat('yyyy-MM-dd').format(_childDob!),
      if (_childGender != null && _childGender!.isNotEmpty)
        'gender': _childGender,
      if (_childBirthPlace.text.trim().isNotEmpty)
        'birthPlace': _childBirthPlace.text.trim(),
      'nationality': _childNationality.text.trim().isEmpty
          ? 'Béninoise'
          : _childNationality.text.trim(),
      if (_childAddress.text.trim().isNotEmpty)
        'address': _childAddress.text.trim(),
      // schoolLevelId = UUID du niveau sélectionné (cartes dynamiques)
      if (!_isProspect) 'schoolLevelId': _candidateType,
      if (_targetClass != null && _targetClass!.isNotEmpty)
        'targetClass': _targetClass,
      'wantsBilingual': false,
      if (_previousSchool.text.trim().isNotEmpty)
        'previousSchool': _previousSchool.text.trim(),
      if (_previousLevel.text.trim().isNotEmpty)
        'previousLevel': _previousLevel.text.trim(),
      if (_changeReason.text.trim().isNotEmpty)
        'changeReason': _changeReason.text.trim(),
      // Responsable légal
      'mainGuardianName': '$parentFirst $parentLast'.trim(),
      if (_parentPhone.text.trim().isNotEmpty)
        'mainGuardianPhone': _parentPhone.text.trim(),
      if (_parentEmail.text.trim().isNotEmpty)
        'mainGuardianEmail': _parentEmail.text.trim(),
      if (_parentRelationship != null && _parentRelationship!.isNotEmpty)
        'mainGuardianRelationship': _parentRelationship,
      if (_parentAddress.text.trim().isNotEmpty)
        'mainGuardianAddress': _parentAddress.text.trim(),
      if (_parentProfession.text.trim().isNotEmpty)
        'mainGuardianProfession': _parentProfession.text.trim(),
      // Message (+ classe souhaitée pour référence humaine)
      if (message.isNotEmpty) 'message': message,
    };
    // Pièces justificatives (data URLs) — mêmes 5 champs que le web.
    for (final String key in _docs.keys) {
      final _DocAttachment? doc = _docs[key];
      if (doc != null && doc.dataUrl.isNotEmpty) {
        payload[key] = <String, dynamic>{
          'fileName': doc.fileName,
          'fileDataUrl': doc.dataUrl,
          'mimeType': doc.mimeType,
          'fileSize': doc.fileSize,
        };
      }
    }

    try {
      final Dio dio = ref.read(apiClientProvider).dio;
      final Response<dynamic> res = await dio.post<dynamic>(
        '/students/admissions-public/upload-apply',
        data: payload,
        options: Options(sendTimeout: const Duration(seconds: 60), receiveTimeout: const Duration(seconds: 60)),
      );
      final dynamic admission =
          (res.data is Map<String, dynamic> ? res.data : const <String, dynamic>{})['admission'];
      String? number;
      if (admission is Map<String, dynamic>) {
        number = admission['admissionNumber']?.toString() ??
            admission['reference']?.toString();
        if (number != null && number.isEmpty) number = null;
      }
      if (!mounted) return;
      setState(() {
        _submitted = true;
        _submitting = false;
        _admissionNumber = number;
      });
    } catch (e) {
      if (!mounted) return;
      String msg = "Erreur lors de la soumission. Vérifiez votre connexion "
          'et réessayez.';
      if (e is DioException) {
        final dynamic data = e.response?.data;
        if (data is Map<String, dynamic>) {
          msg = (data['error'] ?? data['message'] ?? msg).toString();
        } else if (e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.sendTimeout ||
            e.type == DioExceptionType.receiveTimeout) {
          msg = "Délai dépassé lors de l'envoi (documents volumineux). "
              'Réessayez avec une meilleure connexion.';
        }
      }
      setState(() {
        _submitting = false;
        _error = msg;
      });
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // BUILD
  // ─────────────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(gradient: HelmPalette.loginBackdrop),
        child: SafeArea(
          child: _submitted
              ? _buildSuccess()
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      _buildHeader(),
                      const SizedBox(height: 14),
                      _buildSchoolCard(),
                      const SizedBox(height: 14),
                      if (_loadingInfo)
                        ..._buildLoading()
                      else if (_infoFailed)
                        ErrorPanel(
                          message: _infoError ?? '',
                          onRetry: _loadSchoolInfo,
                        )
                      else if (_school == null)
                        _buildNoSchool()
                      else if (_admissionsOpen == false)
                        _buildClosed()
                      else
                        _buildWizard(),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  // ── En-tête (retour + marque) — même disposition que l'écran login ──
  Widget _buildHeader() {
    return Row(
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
          text: const TextSpan(
            children: <InlineSpan>[
              TextSpan(
                text: 'Academia ',
                style: TextStyle(
                  color: Color(0xBF000000),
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
    );
  }

  // ── Carte école sélectionnée (logo réel + nom + badge public) ──
  Widget _buildSchoolCard() {
    final PublicSchool? s = _school;
    return FadeSlideIn(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          gradient: HelmPalette.heroCardGradient,
          borderRadius: BorderRadius.circular(16),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: HelmPalette.navySite.withValues(alpha: 0.30),
              blurRadius: 20,
              offset: const Offset(0, 9),
            ),
          ],
        ),
        child: Row(
          children: <Widget>[
            SchoolLogoAvatar(
              logoUrl: s?.logoUrl,
              tenantId: s?.id,
              size: 46,
              radius: 12,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    s?.name ?? 'Academia Helm',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 3),
                  const Row(
                    children: <Widget>[
                      Icon(Icons.public, size: 11, color: HelmPalette.goldSite),
                      SizedBox(width: 5),
                      Text(
                        'Portail public — aucune authentification requise',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildLoading() {
    return const <Widget>[
      ShimmerBox(width: double.infinity, height: 60, radius: 14),
      SizedBox(height: 10),
      ShimmerBox(width: double.infinity, height: 200, radius: 14),
    ];
  }

  // ── Aucune école sélectionnée : renvoyer à la sélection (étape 1) ──
  Widget _buildNoSchool() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFDE68A)),
      ),
      child: Column(
        children: <Widget>[
          const Icon(Icons.school_outlined,
              size: 26, color: Color(0xFFB45309)),
          const SizedBox(height: 8),
          const Text(
            'Aucune école sélectionnée — choisissez d\'abord votre '
            'établissement pour accéder à sa pré-inscription.',
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 12, color: Color(0xFF92400E), height: 1.4),
          ),
          const SizedBox(height: 12),
          GradientButton(
            label: 'Sélectionner une école',
            icon: Icons.arrow_forward,
            onPressed: () => context.push('/schools'),
            height: 46,
          ),
        ],
      ),
    );
  }

  // ── Admissions fermées — même bloc que le web (bannière rouge + contact) ──
  Widget _buildClosed() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFFEF2F2),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFFCA5A5), width: 1.4),
          ),
          child: Column(
            children: <Widget>[
              Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(
                  color: Color(0xFFFEE2E2),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.error_outline,
                    color: Color(0xFFDC2626), size: 22),
              ),
              const SizedBox(height: 10),
              const Text(
                'Les admissions sont actuellement fermées',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF991B1B),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _admissionsReason ??
                    "La période de soumission des demandes d'admission est "
                    'terminée pour cette année scolaire.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 12, color: Color(0xFF334155), height: 1.45),
              ),
              if (_academicYearName != null &&
                  _academicYearName!.isNotEmpty) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  'Année scolaire concernée : $_academicYearName',
                  style: TextStyle(
                    fontSize: 11,
                    color: HelmPalette.graphite500.withValues(alpha: 0.95),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        // ── Option « Demander des informations » — même proposition web ──
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.15)),
          ),
          child: Column(
            children: <Widget>[
              const Text(
                'Vous souhaitez obtenir des informations ?',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                ),
              ),
              const SizedBox(height: 5),
              const Text(
                "Notre équipe répondra à toutes vos questions sur "
                "l'établissement, les frais de scolarité, les programmes, etc.",
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 11.5, color: HelmPalette.graphite500, height: 1.4),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: OutlinedButton.icon(
                  onPressed: _sendInfoEmail,
                  icon: const Icon(Icons.mail_outline,
                      size: 17, color: Colors.white),
                  label: const Text(
                    'Demander des informations',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  style: OutlinedButton.styleFrom(
                    // ⭐ BOUTON SOLIDE — fond navy plein (aucun transparent).
                    backgroundColor: HelmPalette.navySite,
                    side: BorderSide.none,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _sendInfoEmail() async {
    // mailto: avec sujet encodé en query string (Uri n'a pas de param
    // 'subject' natif).
    final String subject = Uri.encodeComponent("Demande d'informations - Academia Helm");
    final Uri email = Uri.parse('mailto:?subject=$subject');
    try {
      await launchUrl(email, mode: LaunchMode.externalApplication);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text("Aucune application e-mail disponible sur cet appareil."),
      ));
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // WIZARD
  // ─────────────────────────────────────────────────────────────────────────
  Widget _buildWizard() {
    return FadeSlideIn(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border:
              Border.all(color: HelmPalette.navySite.withValues(alpha: 0.10)),
          boxShadow: HelmPalette.cardShadow,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // ── Indicateur d'étapes (3 pastilles — identique au web) ──
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                for (int s = 1; s <= 3; s++) ...<Widget>[
                  _StepPill(step: s, current: _step),
                  if (s < 3)
                    Container(
                      width: 24,
                      height: 2,
                      color: _step > s
                          ? HelmPalette.navySite
                          : const Color(0xFFE2E8F0),
                    ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            Center(
              child: Text(
                _step == 1
                    ? 'Étape 1 sur 3 — Responsable légal'
                    : _step == 2
                        ? "Étape 2 sur 3 — Identité de l'élève"
                        : 'Étape 3 sur 3 — Documents & message',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: HelmPalette.navy900,
                ),
              ),
            ),
            const SizedBox(height: 14),
            if (_error != null) ...<Widget>[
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
              const SizedBox(height: 12),
            ],
            if (_step == 1) _buildStep1(),
            if (_step == 2) _buildStep2(),
            if (_step == 3) _buildStep3(),
            const SizedBox(height: 16),
            // ── Navigation ──
            Row(
              children: <Widget>[
                if (_step > 1)
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: OutlinedButton.icon(
                        onPressed: _back,
                        icon: const Icon(Icons.arrow_back,
                            size: 16, color: HelmPalette.graphite700),
                        label: const Text(
                          'Retour',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: HelmPalette.graphite700,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          // ⭐ BOUTON SOLIDE : fond blanc plein, bordure nette.
                          backgroundColor: Colors.white,
                          side: const BorderSide(
                              color: HelmPalette.borderInput, width: 1.2),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                  ),
                if (_step > 1) const SizedBox(width: 10),
                Expanded(
                  flex: _step > 1 ? 2 : 1,
                  child: GradientButton(
                    label: _step == 3 ? 'Soumettre la demande' : 'Continuer',
                    icon: _step == 3 ? Icons.check_circle_outline : Icons.arrow_forward,
                    loading: _submitting,
                    onPressed: _step == 3 ? _submit : _next,
                    height: 48,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ── ÉTAPE 1 : type de candidat + responsable légal ──
  Widget _buildStep1() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Text(
          'Vous souhaitez inscrire un enfant en',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: HelmPalette.graphite900,
          ),
        ),
        const SizedBox(height: 8),
        if (_levels.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFFBEB),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: const Text(
              "Aucun niveau scolaire configuré pour cet établissement. "
              "Contactez l'administration.",
              style: TextStyle(
                  fontSize: 11.5, color: Color(0xFF92400E), height: 1.4),
            ),
          )
        else
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            // Ratio 1.9 : hauteur ≈ 75 dp — icône + nom + sous-titre sans
            // débordement (RenderFlex overflow).
            childAspectRatio: 1.9,
            children: <Widget>[
              for (final _SchoolLevel level in _levels)
                _LevelCard(
                  name: level.name,
                  classCount:
                      _classes.where((_SchoolClass c) => c.schoolLevelId == level.id).length,
                  selected: _candidateType == level.id,
                  onTap: () => setState(() {
                    _candidateType = level.id;
                    _targetClass = null;
                    _error = null;
                  }),
                ),
              _LevelCard(
                name: 'Juste info',
                description: 'Parent prospect',
                selected: _isProspect,
                icon: Icons.groups,
                onTap: () => setState(() {
                  _candidateType = 'PROSPECT_PARENT';
                  _targetClass = null;
                  _error = null;
                }),
              ),
            ],
          ),
        const SizedBox(height: 16),
        // ── Responsable légal — champs OPTIONNELS (comme le web) ──
        _sectionTitle('Responsable légal', optional: true),
        const SizedBox(height: 8),
        _FieldRow(
          children: <Widget>[
            _Field(
              label: 'Prénom (parent)',
              controller: _parentFirstName,
              hint: 'Prénom',
            ),
            _Field(
              label: 'Nom (parent)',
              controller: _parentLastName,
              hint: 'Nom',
            ),
          ],
        ),
        const SizedBox(height: 10),
        _FieldRow(
          children: <Widget>[
            _Field(
              label: 'Téléphone',
              controller: _parentPhone,
              hint: '+229 90 00 00 00',
              icon: Icons.phone_outlined,
              keyboardType: TextInputType.phone,
            ),
            _Field(
              label: 'Email',
              controller: _parentEmail,
              hint: 'email@exemple.com',
              icon: Icons.mail_outline,
              keyboardType: TextInputType.emailAddress,
            ),
          ],
        ),
        const SizedBox(height: 10),
        _FieldRow(
          children: <Widget>[
            _DropdownField<String>(
              label: 'Lien de parenté',
              value: _parentRelationship,
              items: const <MapEntry<String, String>>[
                MapEntry<String, String>('PERE', 'Père'),
                MapEntry<String, String>('MERE', 'Mère'),
                MapEntry<String, String>('TUTEUR', 'Tuteur / Tutrice'),
                MapEntry<String, String>('ONCLE', 'Oncle'),
                MapEntry<String, String>('TANTE', 'Tante'),
                MapEntry<String, String>('GRAND_PARENT', 'Grand-parent'),
                MapEntry<String, String>('FRERE', 'Frère'),
                MapEntry<String, String>('SOEUR', 'Sœur'),
                MapEntry<String, String>('AUTRE', 'Autre'),
              ],
              onChanged: (String? v) => setState(() => _parentRelationship = v),
            ),
            _Field(
              label: 'Profession',
              controller: _parentProfession,
              hint: 'ex : Commerçant',
            ),
          ],
        ),
        const SizedBox(height: 10),
        _Field(
          label: 'Adresse du responsable',
          controller: _parentAddress,
          hint: 'Quartier, ville',
        ),
      ],
    );
  }

  // ── ÉTAPE 2 : identité de l'enfant + classe souhaitée + vœux ──
  Widget _buildStep2() {
    final List<_SchoolClass> levelClasses = _classesForLevel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _sectionTitle("Identité de l'enfant"),
        const SizedBox(height: 8),
        _FieldRow(
          children: <Widget>[
            _Field(
              label: "Prénom de l'enfant",
              isRequired: true,
              controller: _childFirstName,
              hint: 'Prénom',
            ),
            _Field(
              label: "Nom de l'enfant",
              isRequired: true,
              controller: _childLastName,
              hint: 'Nom',
            ),
          ],
        ),
        const SizedBox(height: 10),
        _FieldRow(
          children: <Widget>[
            _DateField(
              label: 'Date de naissance',
              value: _childDob,
              onPick: () => _pickDob(),
            ),
            _DropdownField<String>(
              label: 'Sexe',
              value: _childGender,
              items: const <MapEntry<String, String>>[
                MapEntry<String, String>('M', 'Masculin'),
                MapEntry<String, String>('F', 'Féminin'),
              ],
              onChanged: (String? v) => setState(() => _childGender = v),
            ),
          ],
        ),
        const SizedBox(height: 10),
        _FieldRow(
          children: <Widget>[
            _Field(
              label: 'Lieu de naissance',
              controller: _childBirthPlace,
              hint: 'Cotonou',
            ),
            _Field(
              label: 'Nationalité',
              controller: _childNationality,
              hint: 'Béninoise',
            ),
          ],
        ),
        const SizedBox(height: 10),
        _Field(
          label: 'Adresse',
          controller: _childAddress,
          hint: 'Quartier, ville',
        ),
        const SizedBox(height: 16),
        _sectionTitle('Vœux académiques'),
        const SizedBox(height: 8),
        _DropdownField<String>(
          label: 'Classe souhaitée',
          isRequired: true,
          value: _targetClass,
          items: <MapEntry<String, String>>[
            for (final _SchoolClass c in levelClasses)
              MapEntry<String, String>(c.id, c.name),
          ],
          onChanged: (String? v) => setState(() => _targetClass = v),
        ),
        if (levelClasses.isEmpty) ...<Widget>[
          const SizedBox(height: 6),
          const Text(
            "Aucune classe configurée pour ce niveau. Contactez "
            "l'administration.",
            style: TextStyle(fontSize: 10.5, color: Color(0xFFB45309)),
          ),
        ],
        const SizedBox(height: 10),
        _FieldRow(
          children: <Widget>[
            _Field(
              label: 'Établissement précédent',
              controller: _previousSchool,
              hint: "Nom de l'école précédente",
            ),
            _Field(
              label: 'Dernière classe fréquentée',
              controller: _previousLevel,
              hint: 'ex : CE1',
            ),
          ],
        ),
        const SizedBox(height: 10),
        _Field(
          label: 'Motif de changement',
          controller: _changeReason,
          hint: 'Déménagement, recherche de meilleure qualité, etc.',
        ),
      ],
    );
  }

  Future<void> _pickDob() async {
    final DateTime now = DateTime.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _childDob ?? DateTime(now.year - 6, now.month, now.day),
      firstDate: DateTime(now.year - 25),
      lastDate: now,
      builder: (BuildContext context, Widget? child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(
            primary: HelmPalette.navySite,
            onPrimary: Colors.white,
          ),
        ),
        child: child!,
      ),
    );
    if (picked != null) setState(() => _childDob = picked);
  }

  // ── ÉTAPE 3 : pièces justificatives + message ──
  Widget _buildStep3() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (!_isProspect) ...<Widget>[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: HelmPalette.navySite.withValues(alpha: 0.14)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  'Pièces justificatives (optionnel)',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy900,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  'Joignez les documents disponibles. Formats : PDF, JPG, '
                  'PNG, WebP (max 20 Mo / fichier).',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: HelmPalette.graphite500.withValues(alpha: 0.95),
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 10),
                for (final _DocSpec spec in _kDocuments)
                  _DocRow(
                    spec: spec,
                    attachment: _docs[spec.key],
                    onPick: () => _pickDocument(spec.key),
                    onRemove: () => setState(() => _docs[spec.key] = null),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],
        _sectionTitle('Message', optional: true),
        const SizedBox(height: 8),
        TextField(
          controller: _message,
          maxLines: 4,
          decoration: _inputDecoration(
            hint: 'Informations complémentaires pour l\'établissement…',
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFFF0F6FF),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: HelmPalette.navySite.withValues(alpha: 0.15)),
          ),
          child: Row(
            children: <Widget>[
              const Icon(Icons.info_outline,
                  size: 15, color: HelmPalette.navySite),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Votre demande sera transmise à '
                  '${_school?.name ?? "l'établissement"} — l\'équipe vous '
                  'recontactera après étude du dossier.',
                  style: TextStyle(
                    fontSize: 10.5,
                    color: HelmPalette.graphite700.withValues(alpha: 0.95),
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Écran de confirmation — même esprit que le web (`preEnrollmentSubmitted`) ──
  Widget _buildSuccess() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _buildHeader(),
          const SizedBox(height: 26),
          FadeSlideIn(
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                    color: HelmPalette.emerald.withValues(alpha: 0.45),
                    width: 1.6),
                boxShadow: HelmPalette.cardShadow,
              ),
              child: Column(
                children: <Widget>[
                  Container(
                    width: 64,
                    height: 64,
                    decoration: const BoxDecoration(
                      color: Color(0xFFDCFCE7),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.check_circle,
                        color: Color(0xFF16A34A), size: 34),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Demande envoyée',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.navy900,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Votre demande de pré-inscription a bien été transmise à '
                    '${_school?.name ?? "l'établissement"}.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: HelmPalette.graphite500.withValues(alpha: 0.95),
                      height: 1.5,
                    ),
                  ),
                  if (_admissionNumber != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: HelmPalette.mist,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        'Référence du dossier : $_admissionNumber',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navy700,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    'Un e-mail de confirmation vous a été envoyé. '
                    "L'établissement vous recontactera pour la suite "
                    '(entretien, documents complémentaires, admission).',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: HelmPalette.graphite500.withValues(alpha: 0.9),
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 18),
                  GradientButton(
                    label: 'Retour au portail',
                    icon: Icons.arrow_back,
                    onPressed: () => context.go('/portal'),
                    height: 48,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String label, {bool optional = false}) {
    return Row(
      children: <Widget>[
        Container(
          width: 3,
          height: 14,
          decoration: BoxDecoration(
            color: HelmPalette.goldSite,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 7),
        Text(
          label,
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: HelmPalette.navy900,
          ),
        ),
        if (optional) ...<Widget>[
          const SizedBox(width: 5),
          Text(
            '(optionnel)',
            style: TextStyle(
              fontSize: 10.5,
              color: HelmPalette.graphite500.withValues(alpha: 0.8),
            ),
          ),
        ],
      ],
    );
  }

  InputDecoration _inputDecoration({String? hint, IconData? icon}) {
    return InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(
        fontSize: 12.5,
        color: HelmPalette.graphite500.withValues(alpha: 0.75),
      ),
      prefixIcon: icon != null
          ? Icon(icon, size: 17, color: HelmPalette.graphite500)
          : null,
      isDense: true,
      contentPadding:
          const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: const BorderSide(color: HelmPalette.borderInput, width: 1.4),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: const BorderSide(color: HelmPalette.borderInput, width: 1.4),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(11),
        borderSide: const BorderSide(color: HelmPalette.navySite, width: 1.7),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Modèles locaux (réponses API publiques) + pièces + specs
// ═══════════════════════════════════════════════════════════════════════════

/// Niveau scolaire (school_levels) — trié côté API (Maternelle < Primaire <
/// Secondaire < Autre).
class _SchoolLevel {
  final String id;
  final String name;
  final String? code;

  const _SchoolLevel({required this.id, required this.name, this.code});

  factory _SchoolLevel.fromJson(Map<String, dynamic> json) => _SchoolLevel(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        code: json['code']?.toString(),
      );
}

/// Classe (classes) — filtrée par `schoolLevelId` pour le select dynamique.
class _SchoolClass {
  final String id;
  final String name;
  final String? code;
  final String? schoolLevelId;

  const _SchoolClass({
    required this.id,
    required this.name,
    this.code,
    this.schoolLevelId,
  });

  factory _SchoolClass.fromJson(Map<String, dynamic> json) => _SchoolClass(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? '',
        code: json['code']?.toString(),
        schoolLevelId: json['schoolLevelId']?.toString(),
      );
}

/// Pièce justificative attachée (data URL base64 — même format que le web).
class _DocAttachment {
  final String fileName;
  final String mimeType;
  final int fileSize;
  final String dataUrl;

  const _DocAttachment({
    required this.fileName,
    required this.mimeType,
    required this.fileSize,
    required this.dataUrl,
  });
}

/// Spécification d'une pièce justificative — MÊMES 5 documents que le web
/// (`birthCertificate, idPhoto, npi, lastReportCard, schoolCertificate`).
class _DocSpec {
  final String key;
  final String label;
  final IconData icon;

  const _DocSpec(this.key, this.label, this.icon);
}

const List<_DocSpec> _kDocuments = <_DocSpec>[
  _DocSpec('birthCertificate', 'Acte de naissance sécurisé',
      Icons.description_outlined),
  _DocSpec('idPhoto', "Photo d'identité", Icons.portrait_outlined),
  _DocSpec('npi', 'NPI (élève)', Icons.badge_outlined),
  _DocSpec('lastReportCard', 'Bulletin précédent', Icons.receipt_long_outlined),
  _DocSpec('schoolCertificate', 'Certificat de scolarité',
      Icons.verified_outlined),
];

// ═══════════════════════════════════════════════════════════════════════════
// Widgets du wizard
// ═══════════════════════════════════════════════════════════════════════════

/// Pastille d'étape — cercle numéroté (✓ si passée), style identique au web.
class _StepPill extends StatelessWidget {
  const _StepPill({required this.step, required this.current});

  final int step;
  final int current;

  @override
  Widget build(BuildContext context) {
    final bool done = current > step;
    final bool active = current >= step;
    return Container(
      width: 22,
      height: 22,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active ? HelmPalette.navySite : const Color(0xFFE2E8F0),
        shape: BoxShape.circle,
      ),
      child: Text(
        done ? '✓' : '$step',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          color: active ? Colors.white : const Color(0xFF94A3B8),
        ),
      ),
    );
  }
}

/// Carte niveau (« Vous souhaitez inscrire un enfant en ») — bordure or
/// quand sélectionnée, fond gold 12 %, compte de classes — comme le web.
class _LevelCard extends StatelessWidget {
  const _LevelCard({
    required this.name,
    required this.selected,
    required this.onTap,
    this.description,
    this.classCount,
    this.icon,
  });

  final String name;
  final String? description;
  final int? classCount;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;

  IconData get _resolvedIcon {
    if (icon != null) return icon!;
    final String n = name.toUpperCase();
    if (n.contains('MATERNELLE')) return Icons.child_care;
    if (n.contains('PRIMAIRE')) return Icons.menu_book;
    if (n.contains('SECONDAIRE')) return Icons.school;
    return Icons.menu_book;
  }

  @override
  Widget build(BuildContext context) {
    final String desc = description ??
        (classCount != null && classCount! > 0
            ? '$classCount classe${classCount! > 1 ? 's' : ''}'
            : 'Aucune classe');
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Ink(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            // ⭐ FOND SOLIDE — sélection = or pâle, sinon bleuté navy pâle.
            color: selected
                ? const Color(0xFFFCF0D4)
                : const Color(0xFFF1F5FB),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? const Color(0xFF9A6E00)
                  : HelmPalette.navySite.withValues(alpha: 0.18),
              width: selected ? 1.8 : 1.3,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(_resolvedIcon,
                  size: 18,
                  color: selected
                      ? const Color(0xFF9A6E00)
                      : HelmPalette.navySite),
              const SizedBox(height: 3),
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: selected
                      ? const Color(0xFF9A6E00)
                      : HelmPalette.navy900,
                ),
              ),
              Text(
                desc,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 9.5,
                  color: HelmPalette.graphite500.withValues(alpha: 0.95),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Ligne 2 champs — grille égale (même rendu que les `grid-cols-2` web).
class _FieldRow extends StatelessWidget {
  const _FieldRow({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(child: children[0]),
        const SizedBox(width: 10),
        Expanded(child: children[1]),
      ],
    );
  }
}

/// Champ texte du wizard — libellé au-dessus (optionnel en gris), bordures
/// arrondies navy, mêmes libellés que le web.
class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.controller,
    this.hint,
    this.icon,
    this.isRequired = false,
    this.keyboardType,
  });

  final String label;
  final TextEditingController controller;
  final String? hint;
  final IconData? icon;
  final bool isRequired;
  final TextInputType? keyboardType;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite900,
                ),
              ),
            ),
            if (!isRequired) ...<Widget>[
              const SizedBox(width: 4),
              Text(
                '(optionnel)',
                style: TextStyle(
                  fontSize: 9.5,
                  color: HelmPalette.graphite500.withValues(alpha: 0.8),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 5),
        TextField(
          controller: controller,
          keyboardType: keyboardType,
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(
              fontSize: 12.5,
              color: HelmPalette.graphite500.withValues(alpha: 0.7),
            ),
            prefixIcon: icon != null
                ? Icon(icon, size: 16, color: HelmPalette.graphite500)
                : null,
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(11),
              borderSide:
                  const BorderSide(color: HelmPalette.borderInput, width: 1.4),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(11),
              borderSide:
                  const BorderSide(color: HelmPalette.borderInput, width: 1.4),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(11),
              borderSide:
                  const BorderSide(color: HelmPalette.navySite, width: 1.7),
            ),
          ),
        ),
      ],
    );
  }
}

/// Champ select — mêmes libellés (« — Sélectionner — ») et valeurs que le
/// web (PERE/MERE/…, M/F, classes UUID).
class _DropdownField<T> extends StatelessWidget {
  const _DropdownField({
    required this.label,
    required this.items,
    required this.onChanged,
    this.value,
    this.isRequired = false,
  });

  final String label;
  final List<MapEntry<String, String>> items;
  final ValueChanged<T?> onChanged;
  final T? value;
  final bool isRequired;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite900,
                ),
              ),
            ),
            if (!isRequired) ...<Widget>[
              const SizedBox(width: 4),
              Text(
                '(optionnel)',
                style: TextStyle(
                  fontSize: 9.5,
                  color: HelmPalette.graphite500.withValues(alpha: 0.8),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 5),
        DropdownButtonFormField<T>(
          value: value,
          isDense: true,
          isExpanded: true,
          icon: const Icon(Icons.expand_more,
              size: 18, color: HelmPalette.graphite500),
          decoration: InputDecoration(
            hintText: '— Sélectionner —',
            hintStyle: TextStyle(
              fontSize: 12.5,
              color: HelmPalette.graphite500.withValues(alpha: 0.7),
            ),
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(11),
              borderSide:
                  const BorderSide(color: HelmPalette.borderInput, width: 1.4),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(11),
              borderSide:
                  const BorderSide(color: HelmPalette.borderInput, width: 1.4),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(11),
              borderSide:
                  const BorderSide(color: HelmPalette.navySite, width: 1.7),
            ),
          ),
          items: <DropdownMenuItem<T>>[
            for (final MapEntry<String, String> e in items)
              DropdownMenuItem<T>(
                value: e.key as T,
                child: Text(
                  e.value,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 12.5, color: HelmPalette.graphite900),
                ),
              ),
          ],
          onChanged: onChanged,
        ),
      ],
    );
  }
}

/// Champ date — sélecteur natif, affichage FR (jj/mm/aaaa).
class _DateField extends StatelessWidget {
  const _DateField({required this.label, required this.value, required this.onPick});

  final String label;
  final DateTime? value;
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final String display = value == null
        ? '— Sélectionner —'
        : DateFormat('dd/MM/yyyy').format(value!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: HelmPalette.graphite900,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Text(
              '(optionnel)',
              style: TextStyle(
                fontSize: 9.5,
                color: HelmPalette.graphite500.withValues(alpha: 0.8),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onPick,
            borderRadius: BorderRadius.circular(11),
            child: Ink(
              height: 42,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                    color: HelmPalette.borderInput, width: 1.4),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.calendar_today_outlined,
                      size: 15, color: HelmPalette.graphite500),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      display,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: value == null
                            ? HelmPalette.graphite500.withValues(alpha: 0.7)
                            : HelmPalette.graphite900,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Ligne pièce justificative — tap = sélection (PDF/JPG/PNG/WebP ≤ 20 Mo),
/// nom + taille affichés, bouton de retrait — comme le composant web.
class _DocRow extends StatelessWidget {
  const _DocRow({
    required this.spec,
    required this.attachment,
    required this.onPick,
    required this.onRemove,
  });

  final _DocSpec spec;
  final _DocAttachment? attachment;
  final VoidCallback onPick;
  final VoidCallback onRemove;

  String get _sizeLabel {
    final _DocAttachment? a = attachment;
    if (a == null) return '';
    final double kb = a.fileSize / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(0)} Ko';
    return '${(kb / 1024).toStringAsFixed(1)} Mo';
  }

  @override
  Widget build(BuildContext context) {
    final _DocAttachment? a = attachment;
    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: a == null ? onPick : null,
          borderRadius: BorderRadius.circular(10),
          child: Ink(
            padding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              color: a != null ? const Color(0xFFF0FDF4) : Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: a != null
                    ? const Color(0xFF86EFAC)
                    : HelmPalette.borderInput,
                width: 1.2,
              ),
            ),
            child: Row(
              children: <Widget>[
                Icon(a != null ? Icons.check_circle : spec.icon,
                    size: 17,
                    color: a != null
                        ? const Color(0xFF16A34A)
                        : HelmPalette.graphite500),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        a?.fileName ?? spec.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight:
                              a != null ? FontWeight.w800 : FontWeight.w600,
                          color: a != null
                              ? const Color(0xFF166534)
                              : HelmPalette.graphite900,
                        ),
                      ),
                      if (a != null)
                        Text(
                          '${spec.label} · $_sizeLabel',
                          style: TextStyle(
                            fontSize: 10,
                            color:
                                HelmPalette.graphite500.withValues(alpha: 0.95),
                          ),
                        ),
                    ],
                  ),
                ),
                if (a != null)
                  IconButton(
                    onPressed: onRemove,
                    icon: const Icon(Icons.close,
                        size: 15, color: HelmPalette.crimson500),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  )
                else
                  const Icon(Icons.upload_file,
                      size: 15, color: HelmPalette.navySite),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
