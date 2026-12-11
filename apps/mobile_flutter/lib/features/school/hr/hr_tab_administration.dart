import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import '../settings/settings_tabs_business.dart';
import 'hr_administration_api.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Administration » (UnifiedAdministrationWorkspace web).
//   • GET    /hr/staff?includePromoter=true   — la fiche du PROMOTEUR est
//                                              AUTO-CRÉÉE côté serveur si absente
//   • GET    /hr/staff/promoter-status        — état de la fiche promoteur
//   • POST   /hr/staff/toggle-promoter        — activer / désactiver
//   • GET    /staff-admin-assignments         — affectations administratives
//   • POST   /staff-admin-assignments         — affecter un poste + niveau
//   • PUT    /staff-admin-assignments/:id     — modifier / désactiver
//   • DELETE /staff-admin-assignments/:id     — supprimer
//
// ⭐ 2026-12-09 — PARITÉ WEB ↔ MOBILE (miroir UnifiedAdministrationWorkspace) :
//   • GET  /settings/bilingual                     — piste FR/EN (école bilingue)
//   • GET  /school-levels                          — niveaux actifs (UUIDs)
//   • POST /hr/staff/:id/generate-credentials      — identifiants par staff
//   • POST /hr/staff/bulk-generate-credentials     — identifiants EN MASSE
//     (modes « sans identifiants » / « tout le personnel »)
//   • GET  /hr/staff/:id/credentials-status        — diagnostic de connexion
//   • PUT  /hr/staff/batch-assign-level            — équipe enseignante
//   • PUT  /hr/staff/:id                           — position / désaffectation
//   • GET/POST/DELETE /staff-admin-assignments/…/accreditations — modules
//     supplémentaires accordés par le promoteur
//   • GET  /settings/signatures                    — signatures (rôle × niveau)
//   • POST /settings/signature/generate            — signature officielle
//   • POST /settings/signature/request-canva-link  — lien de signature email
//   • POST /settings/signature/upload/:token       — dessin/image mobile
//   • POST /settings/signature/reset               — réinitialiser
//   • GET  /settings/stamps?list=true              — cachets officiels/niveau
//   • POST /settings/stamps/generate               — cachets d'un niveau
//   • POST /settings/stamps/generate-for-staff     — cachets nominatifs
//   • GET  /settings/stamps/asset                  — aperçus PNG authentifiés
// ═══════════════════════════════════════════════════════════════════════════

const Map<String, IconData> _roleIcons = <String, IconData>{
  'DIRECTEUR': Icons.admin_panel_settings_outlined,
  'DIRECTEUR_ADJOINT': Icons.shield_outlined,
  'DIRECTEUR_GENERAL': Icons.admin_panel_settings,
  'PROVISEUR': Icons.school,
  'SECRETAIRE': Icons.description_outlined,
  'SECRETAIRE_COMPTABLE': Icons.calculate_outlined,
  'COMPTABLE': Icons.account_balance_wallet_outlined,
  'SURVEILLANT': Icons.visibility_outlined,
  'CENSEUR': Icons.fact_check_outlined,
  'ECONOME': Icons.savings_outlined,
  'INTENDANT': Icons.inventory_2_outlined,
  'PROMOTEUR': Icons.star_outline,
};

/// Libellés des modules accréditables (miroir web ACCREDITATION_MODULES
/// L2419-2430 — mêmes clés que staff-admin-assignment.controller L315-326).
const List<(String, String)> kAccreditationModules = <(String, String)>[
  ('finance', 'Finances & Économat'),
  ('hr', 'Personnel RH'),
  ('pedagogy', 'Organisation Pédagogique'),
  ('exams', 'Examens & Bulletins'),
  ('students', 'Élèves'),
  ('communication', 'Helm Connect'),
  ('discipline', 'Vie Scolaire'),
  ('censeur', 'Espace Censeur'),
  ('director', 'Espace Directeur'),
  ('settings', 'Paramètres'),
];

/// Libellé du poste fléché selon le sexe du titulaire — miroir web
/// adminRoleLabelFor (admin-roles.ts L204-229) : « Directrice » pour une femme.
String hrAdminRoleLabelFor(String adminRole, String? gender) {
  final String key = adminRole.toUpperCase();
  final String label = kAdminRoleLabels[key] ?? adminRole;
  final String g = (gender ?? '').toUpperCase();
  final bool female = g == 'F' || g == 'FEMININ' || g == 'FÉMININ' || g == 'FEMALE' || g == 'WOMAN';
  if (!female) return label;
  switch (key) {
    case 'DIRECTEUR':
      return 'Directrice';
    case 'DIRECTEUR_GENERAL':
      return 'Directrice Générale';
    case 'DIRECTEUR_ADJOINT':
      return 'Directrice Adjointe';
    case 'DIRECTEUR_DES_ETUDES':
      return 'Directrice des Études';
    case 'PROVISEUR':
      return 'La Proviseure';
    case 'SURVEILLANT_GENERAL':
      return 'Surveillante Générale';
    case 'SURVEILLANT':
      return 'Surveillante';
    case 'CENSEUR':
      return 'La Censeure';
    default:
      return label;
  }
}

/// Badge piste linguistique (miroir web L1899-1911 : EN violet, FR jaune,
/// bi-piste gris).
({String label, Color bg, Color fg}) hrTrackBadge(String? trackCode) {
  if (trackCode == 'EN') {
    return (label: 'EN', bg: const Color(0xFFEDE9FE), fg: const Color(0xFF5B21B6));
  }
  if (trackCode == 'FR') {
    return (label: 'FR', bg: const Color(0xFFFEF9C3), fg: const Color(0xFF854D0E));
  }
  return (label: 'FR+EN', bg: const Color(0xFFF1F5F9), fg: const Color(0xFF475569));
}

class HrAdministrationTab extends ConsumerStatefulWidget {
  const HrAdministrationTab({super.key});

  @override
  ConsumerState<HrAdministrationTab> createState() => _HrAdministrationTabState();
}

class _HrAdministrationTabState extends ConsumerState<HrAdministrationTab> {
  HrRepository? _repo;
  HrAdministrationApi? _api;
  bool _loading = true;
  List<HrAdminAssignment> _assignments = const <HrAdminAssignment>[];
  List<HrStaff> _staff = const <HrStaff>[];
  HrPromoterStatus? _promoter;
  bool _busy = false;

  // ⭐ 2026-12-09 — données enrichies (parité web) :
  List<HrAssignmentRow> _assignmentRows = const <HrAssignmentRow>[];
  List<HrStaffRow> _rows = const <HrStaffRow>[];
  List<HrLevelRow> _levels = const <HrLevelRow>[];
  List<HrSignatureRow> _signatures = const <HrSignatureRow>[];
  List<HrStampRow> _stamps = const <HrStampRow>[];
  List<Map<String, dynamic>> _accredOverview = const <Map<String, dynamic>>[];
  bool _bilingual = false;
  // Aperçus de cachets/signatures chargés (clé « type:levelId:sigId »).
  final Map<String, Uint8List?> _assetCache = <String, Uint8List?>{};

  /// Compte connecté promoteur-like (même liste que le web L446-450) —
  /// pilote la visibilité de la section Accréditations.
  bool get _isPromoterLike {
    final String role =
        (ref.read(authControllerProvider).user?.role ?? '').toUpperCase();
    return <String>[
      'PROMOTEUR',
      'PROMOTER',
      'SCHOOL_OWNER',
      'SCHOOL_ADMIN',
      'SUPER_ADMIN',
      'PLATFORM_OWNER',
      'SUPER_DIRECTOR',
    ].contains(role);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// UUID du niveau scolaire pour un code d'unité (MAT/PRI/SEC/MAT_PRI/ALL) —
  /// même résolution que le web (LEVEL_CODE_TO_UNIT + school-levels) :
  /// MAT_PRI et ALL → null (cachet/signature « global établissement »).
  String? _levelIdForUnit(String unit) {
    final String wanted;
    switch (unit.toUpperCase()) {
      case 'MAT':
        wanted = 'MATERNELLE';
        break;
      case 'PRI':
        wanted = 'PRIMAIRE';
        break;
      case 'SEC':
        wanted = 'SECONDAIRE';
        break;
      default:
        return null; // MAT_PRI, ALL → global
    }
    for (final HrLevelRow l in _levels) {
      if (l.code.toUpperCase() == wanted || l.code.toUpperCase().startsWith(wanted)) {
        return l.id;
      }
    }
    return null;
  }

  String _levelLabelForUnit(String unit) =>
      kLevelCodeLabels[unit.toUpperCase()] ?? unit;

  /// Signature existante pour (rôle, niveau) — matching flexible identique au
  /// web (L1962-1982 : par code, par libellé, par premier mot).
  HrSignatureRow? _signatureFor(String adminRole, String roleLabel, String? unit) {
    final String? levelId = _levelIdForUnit(unit ?? '');
    final String roleCode = adminRole.toUpperCase();
    final String firstWord = roleLabel.split(RegExp(r'[\/\s]')).first.trim();
    bool levelMatch(HrSignatureRow s) {
      if (levelId != null) return s.educationLevelId == levelId;
      return s.educationLevelId == null || s.educationLevelId!.isEmpty;
    }
    for (final HrSignatureRow s in _signatures) {
      if ((s.role ?? '').toUpperCase() == roleCode && levelMatch(s)) return s;
    }
    for (final HrSignatureRow s in _signatures) {
      if (s.role == roleLabel && levelMatch(s)) return s;
    }
    for (final HrSignatureRow s in _signatures) {
      if (s.role == firstWord && levelMatch(s)) return s;
    }
    return null;
  }

  Future<Uint8List?> _assetBytes(String key, String type,
      {String? levelId, String? signatureId}) async {
    if (_assetCache.containsKey(key)) return _assetCache[key];
    final Uint8List? bytes = await _api!.stampAssetBytes(
      type: type,
      educationLevelId: levelId,
      signatureId: signatureId,
    );
    _assetCache[key] = bytes;
    return bytes;
  }

  Future<void> _load({bool ensurePromoter = false}) async {
    setState(() => _loading = true);
    try {
      final String? tenantId = hrTenantId(ref);
      final String? yearId = hrAcademicYearId(ref);
      if (tenantId == null || tenantId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= HrRepository(ref.read(apiClientProvider).dio);
      _api ??= HrAdministrationApi(ref.read(apiClientProvider).dio);
      // includePromoter=true → le serveur crée la fiche promoteur si absente
      // (même comportement que le web RH > Administration).
      final List<HrStaff> staff = ensurePromoter
          ? await _repo!.staffWithPromoter(tenantId)
          : await _repo!.staff(tenantId);
      final HrPromoterStatus? promoter = await _repo!.promoterStatus(tenantId);
      // ⭐ 2026-12-09 — chargements enrichis (échec silencieux = section vide,
      // même philosophie que le web) :
      final List<HrStaffRow> rows = await _api!.staffEnriched(tenantId);
      final List<HrAssignmentRow> assignmentRows = yearId == null || yearId.isEmpty
          ? const <HrAssignmentRow>[]
          : await _api!.adminAssignments(yearId);
      final bool bilingual = await _api!.bilingualEnabled();
      final List<HrLevelRow> levels = await _api!.schoolLevels();
      final List<HrSignatureRow> signatures = await _api!.signatures();
      final List<HrStampRow> stamps = await _api!.stampsList();
      List<Map<String, dynamic>> accreds = const <Map<String, dynamic>>[];
      if (_isPromoterLike) {
        accreds = await _api!.accreditationsOverview();
      }
      if (!mounted) return;
      setState(() {
        _staff = staff;
        _promoter = promoter;
        // Affectations enrichies (titulaire, période, piste) — la liste
        // historique reste alimentée pour compatibilité interne.
        _assignments = assignmentRows
            .map((HrAssignmentRow r) => HrAdminAssignment(
                  id: r.id,
                  adminRole: r.adminRole,
                  schoolLevelCode: r.schoolLevelCode,
                  staffName: r.staffName,
                  isActive: r.isActive,
                ))
            .toList();
        _rows = rows;
        _assignmentRows = assignmentRows;
        _bilingual = bilingual;
        _levels = levels;
        _signatures = signatures;
        _stamps = stamps;
        _accredOverview = accreds;
        _assetCache.clear();
        _loading = false;
      });
      // Aperçus de cachets officiels (images authentifiées — chargement après
      // l'affichage pour ne pas retarder la liste).
      _preloadStampAssets();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _preloadStampAssets() async {
    // Cachets officiels par niveau (circulaire + rectangulaire).
    for (final HrStampRow s in _stamps) {
      final String? levelId = s.educationLevelId;
      if (s.hasCircular) {
        await _assetBytes('circular:$levelId', 'circular', levelId: levelId);
      }
      if (s.hasRectangular) {
        await _assetBytes('rectangular:$levelId', 'rectangular', levelId: levelId);
      }
      if (mounted) setState(() {});
    }
    // Signatures officielles existantes (aperçu par ligne d'affectation).
    for (final HrSignatureRow s in _signatures) {
      if (s.hasSignature) {
        await _assetBytes('signature:${s.id}', 'signature', signatureId: s.id);
        if (mounted) setState(() {});
      }
    }
  }

  // ── « Créer ma fiche » — déclenche l'auto-création côté serveur ──
  Future<void> _ensurePromoterFiche() async {
    setState(() => _busy = true);
    try {
      await _load(ensurePromoter: true);
      if (mounted) {
        hrToast(
          context,
          (_promoter?.exists ?? false)
              ? 'Votre fiche promoteur est prête.'
              : 'Aucun compte promoteur détecté — connectez-vous avec le compte '
                  'promoteur de l\u2019établissement.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Bascule visibilité promoteur (POST toggle-promoter) ──
  Future<void> _togglePromoter(bool active) async {
    final bool ok = await hrConfirm(
      context,
      title: active ? 'Réactiver ma fiche' : 'Désactiver ma fiche',
      message: active
          ? 'La fiche du promoteur redevient visible dans toutes les listes RH.'
          : 'La fiche du promoteur sera masquée de toutes les listes RH '
              '(elle reste conservée).',
      confirmLabel: active ? 'Réactiver' : 'Désactiver',
      danger: !active,
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await _repo!.togglePromoter(active);
      if (mounted) hrToast(context, active ? 'Fiche réactivée.' : 'Fiche désactivée.');
      await _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de la bascule.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Affectations administratives ──
  Future<void> _openAssignmentSheet({HrAssignmentRow? assignment}) async {
    final String? yearId = hrAcademicYearId(ref);
    await hrShowSheet(
      context,
      builder: (_) => _AssignmentFormSheet(
        staff: _staff,
        assignment: assignment,
        yearId: yearId,
        bilingual: _bilingual,
        api: _api,
        levelIdForUnit: _levelIdForUnit,
        onSubmit: (Map<String, dynamic> payload, _AssignmentExtras extras) async {
          if (assignment == null) {
            await _repo!.createAdminAssignment(payload);
            if (mounted) hrToast(context, 'Affectation créée.');
          } else {
            await _repo!.updateAdminAssignment(assignment.id, payload);
            if (mounted) hrToast(context, 'Affectation mise à jour.');
          }
          // ── Effets annexes du modal web (non bloquants) ──
          await _runAssignmentExtras(assignment == null, extras, payload);
          if (mounted) Navigator.of(context).pop();
          _load();
        },
      ),
    );
  }

  /// Signature + identifiants demandés dans le modal d'affectation —
  /// mêmes appels que le web (handleAssign L792-835) avec la même tolérance
  /// aux échecs non bloquants.
  Future<void> _runAssignmentExtras(
    bool isCreate,
    _AssignmentExtras extras,
    Map<String, dynamic> payload,
  ) async {
    if (!isCreate || _api == null) return;
    final HrStaff? staff =
        _staff.where((HrStaff s) => s.id == payload['staffId']).firstOrNull;
    if (staff == null) return;
    final String roleLabel = extras.functionLabel.trim().isNotEmpty
        ? extras.functionLabel.trim()
        : hrAdminRoleLabelFor('${payload['adminRole'] ?? ''}', staff.gender);
    final String? levelId = _levelIdForUnit('${payload['schoolLevelCode'] ?? ''}');

    // 1. Signature (mode choisi dans le modal).
    try {
      if (extras.signatureMode == 'official') {
        await _api!.signatureGenerate(
          role: roleLabel,
          holderFirstName: staff.firstName,
          holderLastName: staff.lastName,
          educationLevelId: levelId,
        );
        if (mounted) {
          hrToast(context, 'Signature officielle générée pour ${staff.fullName}.');
        }
      } else if ((extras.signatureMode == 'draw' || extras.signatureMode == 'upload') &&
          extras.signatureDataUrl != null) {
        // Dessin mobile / image téléversée → mint d'un token via le flux
        // canva (le web persiste ces modes uniquement côté navigateur) puis
        // dépôt du PNG sur l'endpoint public signature/upload/:token.
        final Map<String, dynamic>? link = await _api!.signatureRequestCanvaLink(
          staffId: staff.id,
          role: roleLabel,
          holderFirstName: staff.firstName,
          holderLastName: staff.lastName,
          email: staff.email ?? '',
          educationLevelId: levelId,
        );
        final String signatureUrl = '${link?['signatureUrl'] ?? ''}';
        final String token = signatureUrl.split('/').last;
        if (token.isNotEmpty) {
          await _api!.signatureUploadByToken(token, extras.signatureDataUrl!);
          if (mounted) {
            hrToast(context, 'Signature enregistrée pour ${staff.fullName}.');
          }
        } else if (mounted) {
          hrToast(context,
              'Signature non enregistrée — l\u2019email du titulaire est requis.',
              error: true);
        }
      }
    } on ApiException catch (e) {
      if (mounted) hrToast(context, 'Signature : ${e.message}', error: true);
    } catch (_) {
      // Non bloquant (même comportement que le web — console.warn).
    }

    // 2. Identifiants de connexion (checkbox du modal).
    if (extras.sendCredentials && (staff.email ?? '').isNotEmpty) {
      try {
        final Map<String, dynamic>? res = await _api!.generateCredentials(staff.id);
        final bool emailSent = res?['emailSent'] != false;
        if (!emailSent && mounted) {
          hrToast(
            context,
            'Email identifiants NON envoyé (${res?['emailError'] ?? res?['message'] ?? 'cause inconnue'}) — '
            'les identifiants ont été générés, réessayez l\u2019envoi plus tard.',
            error: true,
          );
        } else if (res?['loginVerified'] == false && mounted) {
          hrToast(context,
              'Identifiants envoyés — mais connexion À VÉRIFIER (diagnostic disponible).',
              error: true);
        } else if (mounted) {
          hrToast(context, 'Identifiants envoyés à ${staff.fullName}.');
        }
      } on ApiException catch (e) {
        if (mounted) hrToast(context, 'Identifiants : ${e.message}', error: true);
      } catch (_) {
        // Non bloquant.
      }
    }
  }

  Future<void> _deleteAssignment(HrAssignmentRow a) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Supprimer l\u2019affectation',
      message: '${hrAdminRoleLabelFor(a.adminRole, a.staffGender)} '
          '(${a.staffName ?? 'non affecté'}) sera retiré pour ce niveau.',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    try {
      await _repo!.deleteAdminAssignment(a.id);
      if (mounted) hrToast(context, 'Affectation supprimée.');
      _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de la suppression.', error: true);
    }
  }

  Future<void> _toggleAssignmentActive(HrAssignmentRow a) async {
    setState(() => _busy = true);
    try {
      await _repo!.updateAdminAssignment(a.id, <String, dynamic>{'isActive': !a.isActive});
      if (mounted) {
        hrToast(context, a.isActive ? 'Affectation désactivée.' : 'Affectation réactivée.');
      }
      await _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de la bascule.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Identifiants unitaires (POST generate-credentials) ──
  Future<void> _sendCredentials(HrAssignmentRow a) async {
    final String staffId = a.staffId ?? '';
    if (staffId.isEmpty) {
      hrToast(context, 'Aucun staff lié à cette affectation.', error: true);
      return;
    }
    final String name = a.staffName ?? 'du staff';
    final bool hasAccount =
        _rows.any((HrStaffRow r) => r.id == staffId && r.hasUserAccount);
    if (hasAccount) {
      final bool ok = await hrConfirm(
        context,
        title: 'Renvoyer les identifiants',
        message: '$name a DÉJÀ des identifiants.\n\n'
            'Un NOUVEAU mot de passe va être généré : l\u2019ancien cessera '
            'immédiatement de fonctionner. $name devra utiliser le mot de '
            'passe du DERNIER email reçu.\n\nContinuer ?',
        confirmLabel: 'Renvoyer',
        danger: true,
      );
      if (!ok) return;
    }
    setState(() => _busy = true);
    try {
      final Map<String, dynamic>? res = await _api!.generateCredentials(staffId);
      if (mounted) {
        if (res?['emailSent'] == false) {
          hrToast(
            context,
            'Email NON envoyé à $name. Cause : ${res?['emailError'] ?? res?['message'] ?? 'cause inconnue'}. '
            'Les identifiants ont bien été générés — réessayez plus tard.',
            error: true,
          );
        } else if (res?['loginVerified'] == false) {
          hrToast(context, 'Identifiants envoyés — connexion À VÉRIFIER.', error: true);
        } else {
          hrToast(context,
              res?['message'] ?? 'Identifiants envoyés à $name.');
        }
      }
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de l\u2019envoi des identifiants.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Diagnostic de connexion (GET credentials-status — lecture seule) ──
  Future<void> _checkCredentials(HrAssignmentRow a) async {
    final String staffId = a.staffId ?? '';
    if (staffId.isEmpty) return;
    setState(() => _busy = true);
    try {
      final Map<String, dynamic>? raw = await _api!.credentialsStatus(staffId);
      if (!mounted) return;
      if (raw == null) {
        hrToast(context, 'Diagnostic indisponible (réseau).', error: true);
        return;
      }
      final HrCredentialsStatus status = HrCredentialsStatus.fromJson(raw);
      await showDialog<void>(
        context: context,
        builder: (BuildContext ctx) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Text(
            status.titleFor(a.staffName ?? ''),
            style: const TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: HelmPalette.navy900,
            ),
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  if (status.summary != null && status.summary!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        status.summary!,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: HelmPalette.graphite700,
                          height: 1.5,
                        ),
                      ),
                    ),
                  for (final String line in status.lines)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        line,
                        style: const TextStyle(
                          fontSize: 11,
                          color: HelmPalette.graphite500,
                          height: 1.45,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Fermer'),
            ),
          ],
        ),
      );
    } catch (_) {
      if (mounted) hrToast(context, 'Diagnostic impossible.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Identifiants EN MASSE (POST bulk-generate-credentials) ──
  Future<void> _bulkCredentials({required bool withoutOnly}) async {
    final List<String> targets = withoutOnly
        ? const <String>[]
        : _rows.map((HrStaffRow r) => r.id).toList();
    final int withoutCount = _rows.where((HrStaffRow r) => !r.hasUserAccount).length;
    final String label = withoutOnly
        ? '$withoutCount membre(s) du personnel SANS identifiants'
        : 'tout le personnel (${targets.length} membre(s))';
    if (!withoutOnly && targets.isEmpty) {
      hrToast(context, 'Aucun membre du personnel à traiter.');
      return;
    }
    if (withoutOnly && withoutCount == 0) {
      hrToast(context, 'Tout le personnel a déjà des identifiants.');
      return;
    }
    final bool ok = await hrConfirm(
      context,
      title: 'Envoyer les identifiants en masse',
      message: 'Envoyer les identifiants de connexion par email à $label ?\n\n'
          'Chaque membre recevra un email professionnel avec ses identifiants '
          '(nom d\u2019utilisateur + mot de passe temporaire).'
          '${withoutOnly ? '' : '\n\nAttention : les membres qui ont DÉJÀ des identifiants recevront un NOUVEAU mot de passe qui remplacera l\u2019ancien.'}',
      confirmLabel: 'Envoyer',
      danger: !withoutOnly,
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      final Map<String, dynamic>? res = await _api!.bulkGenerateCredentials(
        staffIds: withoutOnly ? null : targets,
        onlyWithoutAccount: withoutOnly ? true : null,
      );
      final Map<String, dynamic> summary =
          res?['summary'] is Map<String, dynamic>
              ? res!['summary'] as Map<String, dynamic>
              : const <String, dynamic>{};
      final int sent = summary['sent'] is num ? (summary['sent'] as num).toInt() : 0;
      final int failed = summary['failed'] is num ? (summary['failed'] as num).toInt() : 0;
      final int emailsFailed = summary['emailsFailed'] is num
          ? (summary['emailsFailed'] as num).toInt()
          : 0;
      if (mounted) {
        hrToast(
          context,
          'Identifiants envoyés en masse — $sent envoi(s) effectué(s)'
          '${failed > 0 ? ' · $failed échec(s)' : ''}'
          '${emailsFailed > 0 ? ' · $emailsFailed email(s) NON parti(s) (identifiants générés — réessayez plus tard)' : ''}.',
          error: failed > 0 || emailsFailed > 0,
        );
      }
      _load(); // rafraîchit les badges « Sans identifiants »
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de l\u2019envoi en masse.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Équipe enseignante : affecter / modifier / retirer ──
  Future<void> _openTeacherAssignSheet() async {
    if (_api == null) return;
    await hrShowSheet(
      context,
      builder: (_) => _TeacherAssignSheet(
        staff: _staff,
        levels: _levels,
        bilingual: _bilingual,
        onSubmit: (HrStaff staff, String? levelId, String? position,
            List<String> languages) async {
          final Map<String, dynamic> body = <String, dynamic>{
            if (levelId != null && levelId.isNotEmpty) 'schoolLevelId': levelId,
            if (position != null && position.isNotEmpty) 'position': position,
            if (staff.roleType.toUpperCase() != 'TEACHER') 'roleType': 'TEACHER',
          };
          await _api!.updateStaff(staff.id, body);
          if (_bilingual && languages.isNotEmpty && levelId != null && levelId.isNotEmpty) {
            // Piste FR/EN — uniquement via batch-assign-level (languages est
            // hors du UpdateStaffDto côté backend).
            await _api!.batchAssignLevel(
              staffIds: <String>[staff.id],
              schoolLevelId: levelId,
              languages: languages,
            );
          }
          if (mounted) {
            hrToast(context,
                '${staff.fullName} a été affecté(e) à l\u2019équipe enseignante.');
          }
          _load();
        },
      ),
    );
  }

  Future<void> _openTeacherEditSheet(HrStaffRow teacher) async {
    if (_api == null) return;
    await hrShowSheet(
      context,
      builder: (_) => _TeacherEditSheet(
        teacher: teacher,
        levels: _levels,
        bilingual: _bilingual,
        onSubmit: (String levelId, String position, List<String> languages) async {
          await _api!.updateStaff(teacher.id, <String, dynamic>{
            'schoolLevelId': levelId,
            if (position.isNotEmpty) 'position': position,
          });
          if (_bilingual) {
            await _api!.batchAssignLevel(
              staffIds: <String>[teacher.id],
              schoolLevelId: levelId,
              languages: languages,
            );
          }
          if (mounted) {
            hrToast(context,
                'L\u2019affectation de ${teacher.fullName} a été modifiée.');
          }
          _load();
        },
      ),
    );
  }

  Future<void> _removeTeacher(HrStaffRow teacher) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Retirer l\u2019enseignant',
      message: '${teacher.fullName} sera retiré(e) de l\u2019équipe enseignante '
          '(il restera dans le personnel).',
      confirmLabel: 'Retirer',
      danger: true,
    );
    if (!ok || _api == null) return;
    setState(() => _busy = true);
    try {
      await _api!.updateStaff(teacher.id, <String, dynamic>{'schoolLevelId': null});
      if (mounted) hrToast(context, '${teacher.fullName} a été retiré(e).');
      await _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors du retrait.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Toggle piste FR/EN d'un enseignant — PUT /hr/staff/batch-assign-level
  /// avec la liste des langues (nécessite le niveau courant du staff).
  Future<void> _toggleTeacherLanguage(HrStaffRow teacher, String lang) async {
    if (teacher.schoolLevelId == null || teacher.schoolLevelId!.isEmpty) {
      hrToast(context,
          'Affectez d\u2019abord ${teacher.fullName} à un niveau (Modifier).',
          error: true);
      return;
    }
    final List<String> current = teacher.assignedLanguages.isEmpty
        ? <String>['FR']
        : List<String>.of(teacher.assignedLanguages);
    if (current.contains(lang)) {
      current.remove(lang);
    } else {
      current.add(lang);
    }
    // Jamais vide : le web retombe sur ['FR'] (L1557).
    final List<String> finalLangs = current.isEmpty ? <String>['FR'] : current;
    setState(() => _busy = true);
    try {
      await _api!.batchAssignLevel(
        staffIds: <String>[teacher.id],
        schoolLevelId: teacher.schoolLevelId!,
        languages: finalLangs,
      );
      if (mounted) {
        hrToast(context,
            'Piste de ${teacher.fullName} : ${finalLangs.join(' + ')}.');
      }
      await _load();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de la bascule de piste.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Accréditations (promoteur) ──
  Future<void> _toggleAccreditation(String staffId, String module, bool granted) async {
    if (_api == null) return;
    final String staffLabel = _rows
            .where((HrStaffRow r) => r.id == staffId)
            .map((HrStaffRow r) => r.fullName)
            .firstOrNull ??
        'ce membre';
    setState(() => _busy = true);
    try {
      if (granted) {
        await _api!.revokeAccreditation(staffId, module);
        if (mounted) {
          hrToast(context, 'Accréditation retirée — $staffLabel ne verra plus ce module.');
        }
      } else {
        await _api!.grantAccreditation(staffId, module);
        if (mounted) {
          hrToast(context,
              'Accréditation accordée — $staffLabel verra ce module après rechargement de sa session.');
        }
      }
      final List<Map<String, dynamic>> accreds = await _api!.accreditationsOverview();
      if (mounted) setState(() => _accredOverview = accreds);
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Opération impossible.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Cachets officiels d'un niveau (POST stamps/generate) ──
  Future<void> _generateStamps({String? levelId, String? levelName}) async {
    if (_api == null) return;
    setState(() => _busy = true);
    try {
      await _api!.stampsGenerate(
        formats: const <String>['circular', 'rectangular', 'oval'],
        educationLevelId: levelId,
      );
      if (mounted) {
        hrToast(context,
            'Cachets officiels générés${levelName == null ? '' : ' — $levelName'}.');
      }
      final List<HrStampRow> stamps = await _api!.stampsList();
      if (mounted) {
        setState(() {
          _stamps = stamps;
          _assetCache.clear();
        });
      }
      _preloadStampAssets();
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de la génération des cachets.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Cachets NOMINATIFS du titulaire d'une affectation ──
  Future<void> _generateStaffStamps(HrAssignmentRow a) async {
    if (_api == null) return;
    final String holderName = a.staffName ?? '';
    if (holderName.isEmpty) {
      hrToast(context, 'Aucun titulaire — affectez d\u2019abord un collaborateur.',
          error: true);
      return;
    }
    final String roleLabel = hrAdminRoleLabelFor(a.adminRole, a.staffGender);
    setState(() => _busy = true);
    try {
      await _api!.stampsGenerateForStaff(
        holderName: holderName,
        holderRole: roleLabel,
        educationLevelId: _levelIdForUnit(a.schoolLevelCode),
      );
      if (mounted) {
        hrToast(context,
            'Cachets nominatifs générés pour $holderName ($roleLabel).');
      }
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de la génération du cachet.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Tuile d'affectation enrichie (résolution signature + aperçu une fois).
  Widget _buildAssignmentTile(HrAssignmentRow a) {
    final String roleLabel = hrAdminRoleLabelFor(a.adminRole, a.staffGender);
    final HrSignatureRow? signature = _signatureFor(a.adminRole, roleLabel, a.schoolLevelCode);
    final Uint8List? signatureBytes =
        signature == null ? null : _assetCache['signature:${signature.id}'];
    return _AssignmentTile(
      a: a,
      busy: _busy,
      roleLabel: roleLabel,
      hasUserAccount:
          a.staffId != null && _rows.any((HrStaffRow r) => r.id == a.staffId && r.hasUserAccount),
      signature: signature,
      signatureBytes: signatureBytes,
      onEdit: () => _openAssignmentSheet(assignment: a),
      onToggle: () => _toggleAssignmentActive(a),
      onDelete: () => _deleteAssignment(a),
      onSendCredentials: () => _sendCredentials(a),
      onCheckCredentials: () => _checkCredentials(a),
      onSignatureLink: () => _sendSignatureLink(a),
      onResetSignature: () => _resetSignature(a),
      onStamps: () => _generateStaffStamps(a),
    );
  }

  // ── Lien de signature par email (canva) pour un titulaire ──
  Future<void> _sendSignatureLink(HrAssignmentRow a) async {
    if (_api == null) return;
    final String email = a.staffEmail ?? '';
    if (email.isEmpty) {
      hrToast(context,
          'Cet employé n\u2019a pas d\u2019email enregistré — impossible d\u2019envoyer le lien.',
          error: true);
      return;
    }
    final String roleLabel = hrAdminRoleLabelFor(a.adminRole, a.staffGender);
    setState(() => _busy = true);
    try {
      final Map<String, dynamic>? res = await _api!.signatureRequestCanvaLink(
        staffId: a.staffId,
        role: roleLabel,
        holderFirstName: (a.staffName ?? '').split(' ').first,
        holderLastName: (a.staffName ?? '').split(' ').skip(1).join(' '),
        email: email,
        educationLevelId: _levelIdForUnit(a.schoolLevelCode),
      );
      if (mounted) {
        final String holder = a.staffName ?? '';
        hrToast(
            context,
            res?['success'] == true
                ? 'Lien de signature envoyé par email à $holder ($email).'
                : 'Lien de signature généré : ${res?['signatureUrl'] ?? ''}');
      }
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de l\u2019envoi du lien.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ── Réinitialiser la signature d'un poste (POST signature/reset) ──
  Future<void> _resetSignature(HrAssignmentRow a) async {
    if (_api == null) return;
    final bool ok = await hrConfirm(
      context,
      title: 'Réinitialiser la signature',
      message: 'La signature du poste « ${hrAdminRoleLabelFor(a.adminRole, a.staffGender)} » '
          'sera effacée — le titulaire devra re-signer (le lien de signature '
          'réapparaîtra).',
      confirmLabel: 'Réinitialiser',
      danger: true,
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await _api!.signatureReset(
        role: hrAdminRoleLabelFor(a.adminRole, a.staffGender),
        educationLevelId: _levelIdForUnit(a.schoolLevelCode),
      );
      if (mounted) hrToast(context, 'Signature réinitialisée.');
      final List<HrSignatureRow> sigs = await _api!.signatures();
      if (mounted) setState(() => _signatures = sigs);
    } on ApiException catch (e) {
      if (mounted) hrToast(context, e.message, error: true);
    } catch (_) {
      if (mounted) hrToast(context, 'Erreur lors de la réinitialisation.', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          for (int i = 0; i < 6; i++) ...<Widget>[
            const ShimmerBox(width: double.infinity, height: 62, radius: 12),
            const SizedBox(height: 8),
          ],
        ],
      );
    }
    final int withoutAccountCount =
        _rows.where((HrStaffRow r) => !r.hasUserAccount).length;
    final List<HrStaffRow> teachers = _rows
        .where((HrStaffRow r) => r.roleType.toUpperCase() == 'TEACHER')
        .toList();
    final int unassignedTeachers =
        teachers.where((HrStaffRow r) => r.schoolLevelId == null || r.schoolLevelId!.isEmpty).length;
    return RefreshIndicator(
      onRefresh: () => _load(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Fiche du promoteur (statut + actions) ──
          FadeSlideIn(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: (_promoter?.exists ?? false)
                      ? HelmPalette.navySite.withValues(alpha: 0.18)
                      : HelmPalette.borderLight,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: HelmPalette.goldSite.withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.star_outline,
                            size: 16, color: HelmPalette.navySite),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          'Ma fiche (promoteur)',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900,
                          ),
                        ),
                      ),
                      if (_promoter?.exists ?? false)
                        HrStatusBadge(
                          label: (_promoter!.active) ? 'Active' : 'Désactivée',
                          bg: _promoter!.active
                              ? kStaffStatusBadges['ACTIVE']!.bg
                              : kStaffStatusBadges['INACTIVE']!.bg,
                          fg: _promoter!.active
                              ? kStaffStatusBadges['ACTIVE']!.fg
                              : kStaffStatusBadges['INACTIVE']!.fg,
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    (_promoter?.exists ?? false)
                        ? 'Fiche : ${_promoter!.promoterName ?? '—'} — elle alimente les '
                            'cachets et signatures officiels des documents.'
                        : 'Aucune fiche promoteur — le serveur la crée '
                            'automatiquement à partir de votre compte.',
                    style: const TextStyle(
                      fontSize: 10.5,
                      color: HelmPalette.graphite500,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      if (!(_promoter?.exists ?? false))
                        HrActionChip(
                          label: 'Créer ma fiche',
                          icon: Icons.badge_outlined,
                          onTap: _busy ? () {} : _ensurePromoterFiche,
                        )
                      else ...<Widget>[
                        if (!(_promoter!.active))
                          HrActionChip(
                            label: 'Réactiver ma fiche',
                            icon: Icons.restore_outlined,
                            onTap: _busy ? () {} : () => _togglePromoter(true),
                          )
                        else
                          HrActionChip(
                            label: 'Désactiver ma fiche',
                            icon: Icons.archive_outlined,
                            danger: true,
                            onTap: _busy ? () {} : () => _togglePromoter(false),
                          ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          // ⭐ 2026-12-09 — ZONE DE SIGNATURE DU DIRECTEUR CONNECTÉ (parité
          //    web UnifiedAdministrationWorkspace) : la zone « Ma signature de
          //    direction » apparaît ICI dès que le compte est directeur affecté
          //    (RH → Administration) — correctif « Aucun individu n'a été
          //    trouvé pour votre compte / zone absente ». Même endpoint que le
          //    web (/hr/director-signature) ; la section affiche elle-même le
          //    bandeau explicatif si aucun poste de direction n'est résolu.
          HrSectionHeader(title: 'Ma signature de direction'),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              'Dessinez UNE FOIS votre signature : elle est apposée '
              'automatiquement sur les bulletins des niveaux qui vous sont '
              'affectés ci-dessous.',
              style: const TextStyle(
                fontSize: 10.5,
                color: HelmPalette.graphite500,
                height: 1.45,
              ),
            ),
          ),
          const DirectorSignatureSection(hideWhenNotAllowed: false),
          const SizedBox(height: 14),

          // ⭐ 2026-12-09 — IDENTIFIANTS EN MASSE (miroir web L1749-1796) :
          //    un seul clic pour tout le personnel, ou pour les « sans
          //    identifiants » uniquement.
          HrSectionHeader(title: 'Identifiants de connexion'),
          FadeSlideIn(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: HelmPalette.navySite.withValues(alpha: 0.03),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                    color: HelmPalette.navySite.withValues(alpha: 0.16)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: HelmPalette.navySite,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: const Icon(Icons.mark_email_unread_outlined,
                            size: 15, color: Colors.white),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          'Envoi en masse',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _rows.isEmpty
                        ? 'Aucun membre du personnel chargé.'
                        : withoutAccountCount > 0
                            ? '$withoutAccountCount membre(s) n\u2019ont PAS ENCORE '
                                'd\u2019identifiants · ${_rows.length} membre(s) au total.'
                            : 'Tout le personnel (${_rows.length}) a déjà des '
                                'identifiants — un envoi les régénère (nouveaux '
                                'mots de passe temporaires).',
                    style: const TextStyle(
                      fontSize: 10.5,
                      color: HelmPalette.graphite500,
                      height: 1.45,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      HrActionChip(
                        label: 'Aux $withoutAccountCount sans identifiants',
                        icon: Icons.forward_to_inbox_outlined,
                        onTap: _busy || withoutAccountCount == 0
                            ? () {}
                            : () => _bulkCredentials(withoutOnly: true),
                      ),
                      HrActionChip(
                        label: 'Tout le personnel (${_rows.length})',
                        icon: Icons.groups_2,
                        onTap: _busy || _rows.isEmpty
                            ? () {}
                            : () => _bulkCredentials(withoutOnly: false),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          HrSectionHeader(
            title: 'Affectations administratives',
            trailing: Text(
              '${_assignmentRows.length} affectation(s)',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              'Poste | Titulaire | Période | Signature — cette configuration '
              'alimente les cachets nominatifs et les signatures appliquées '
              'automatiquement aux bulletins, reçus de paiement et registres.',
              style: const TextStyle(
                fontSize: 10.5,
                color: HelmPalette.graphite500,
                height: 1.45,
              ),
            ),
          ),

          FadeSlideIn(
            child: GradientButton(
              label: 'Affecter un poste administratif',
              icon: Icons.admin_panel_settings_outlined,
              height: 44,
              onPressed: () => _openAssignmentSheet(),
            ),
          ),
          const SizedBox(height: 12),

          if (_assignmentRows.isEmpty)
            const HrEmptyState(
              message:
                  'Aucune affectation administrative pour cette année — '
                  'affectez les postes (directeur, comptable, secrétaire…) '
                  'avec « Affecter un poste administratif ».',
              icon: Icons.badge_outlined,
            )
          else
            for (int i = 0; i < _assignmentRows.length; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _buildAssignmentTile(_assignmentRows[i]),
              ),
          const SizedBox(height: 16),

          // ⭐ 2026-12-09 — ÉQUIPE ENSEIGNANTE (miroir web Section 2) :
          //    assignation, piste FR/EN par enseignant, retrait.
          HrSectionHeader(
            title: 'Équipe enseignante',
            trailing: Text(
              '${teachers.length} enseignant(s)${unassignedTeachers > 0 ? ' · $unassignedTeachers non affecté(s)' : ''}',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              _bilingual
                  ? 'Affectez chaque enseignant à un niveau et marquez sa piste '
                      'linguistique (FR/EN) — école bilingue détectée.'
                  : 'Affectez chaque enseignant à son niveau scolaire '
                      '(maternelle, primaire, secondaire).',
              style: const TextStyle(
                fontSize: 10.5,
                color: HelmPalette.graphite500,
                height: 1.45,
              ),
            ),
          ),
          FadeSlideIn(
            child: GradientButton(
              label: 'Affecter un enseignant',
              icon: Icons.graduation_cap_outlined,
              height: 44,
              onPressed: _busy ? () {} : _openTeacherAssignSheet,
            ),
          ),
          const SizedBox(height: 12),
          if (teachers.isEmpty)
            const HrEmptyState(
              message:
                  'Aucun enseignant dans le personnel — embauchez d\u2019abord du '
                  'personnel (Recrutement ou Collaborateurs), puis affectez-le '
                  'à un niveau ici.',
              icon: Icons.school_outlined,
            )
          else
            for (int i = 0; i < teachers.length; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 30) % 400),
                child: _TeacherTile(
                  teacher: teachers[i],
                  bilingual: _bilingual,
                  busy: _busy,
                  onEdit: () => _openTeacherEditSheet(teachers[i]),
                  onRemove: () => _removeTeacher(teachers[i]),
                  onToggleLanguage: (String lang) =>
                      _toggleTeacherLanguage(teachers[i], lang),
                ),
              ),
          const SizedBox(height: 16),

          // ⭐ 2026-12-09 — CACHETS OFFICIELS (miroir GeneratedStampsSignatures
          //    web) : cachets par niveau + aperçus authentifiés.
          HrSectionHeader(
            title: 'Cachets officiels',
            trailing: Text(
              '${_stamps.length} niveau(x)',
              style: const TextStyle(fontSize: 10, color: HelmPalette.graphite500),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              'Cachets ronds et rectangles de l\u2019établissement par niveau '
              'scolaire — apposés sur les documents officiels (bulletins, '
              'reçus, registres). Le profil d\u2019identité de l\u2019école '
              '(Paramètres → Identité) alimente leur contenu.',
              style: const TextStyle(
                fontSize: 10.5,
                color: HelmPalette.graphite500,
                height: 1.45,
              ),
            ),
          ),
          if (_stamps.isEmpty)
            FadeSlideIn(
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: HelmPalette.borderLight),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      'Aucun cachet généré pour l\u2019instant.',
                      style: TextStyle(
                          fontSize: 11.5, color: HelmPalette.graphite500),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: <Widget>[
                        HrActionChip(
                          label: 'Générer les cachets (global)',
                          icon: Icons.approval_outlined,
                          onTap: _busy ? () {} : () => _generateStamps(),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            )
          else
            for (int i = 0; i < _stamps.length; i++)
              FadeSlideIn(
                delay: Duration(milliseconds: (i * 40) % 400),
                child: _StampTile(
                  stamp: _stamps[i],
                  busy: _busy,
                  circularBytes: _assetCache['circular:${_stamps[i].educationLevelId}'],
                  rectangularBytes: _assetCache['rectangular:${_stamps[i].educationLevelId}'],
                  onGenerate: () => _generateStamps(
                    levelId: _stamps[i].educationLevelId,
                    levelName: _stamps[i].educationLevelName ?? 'global',
                  ),
                ),
              ),
          const SizedBox(height: 16),

          // ⭐ 2026-12-09 — ACCRÉDITATIONS DES MODULES (miroir web L2410-2584,
          //    promoteur uniquement comme sur le web) :
          //    donner à un membre l'accès à des modules supplémentaires.
          if (_isPromoterLike) ...<Widget>[
            HrSectionHeader(title: 'Accréditations des modules'),
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                'Accordez à un membre du personnel l\u2019accès à des modules '
                'qu\u2019il ne voit pas dans son interface (ex. : Finance à un '
                'Directeur). Le module apparaît dans son menu après '
                'rechargement de sa session — son périmètre de niveau reste '
                'appliqué aux données.',
                style: const TextStyle(
                  fontSize: 10.5,
                  color: HelmPalette.graphite500,
                  height: 1.45,
                ),
              ),
            ),
            _AccreditationSection(
              staff: _staff,
              overview: _accredOverview,
              busy: _busy,
              onToggle: (String staffId, String module, bool granted) =>
                  _toggleAccreditation(staffId, module, granted),
            ),
            const SizedBox(height: 16),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile affectation enrichie — colonnes web « Poste | Titulaire | Période |
// Signature | Actions » (L1858-2101) adaptées en tuile mobile.
// ─────────────────────────────────────────────────────────────────────────────
class _AssignmentTile extends StatelessWidget {
  const _AssignmentTile({
    required this.a,
    required this.busy,
    required this.roleLabel,
    required this.hasUserAccount,
    required this.signature,
    required this.signatureBytes,
    required this.onEdit,
    required this.onToggle,
    required this.onDelete,
    required this.onSendCredentials,
    required this.onCheckCredentials,
    required this.onSignatureLink,
    required this.onResetSignature,
    required this.onStamps,
  });

  final HrAssignmentRow a;
  final bool busy;
  final String roleLabel;
  final bool hasUserAccount;
  final HrSignatureRow? signature;
  final Uint8List? signatureBytes;
  final VoidCallback onEdit;
  final VoidCallback onToggle;
  final VoidCallback onDelete;
  final VoidCallback onSendCredentials;
  final VoidCallback onCheckCredentials;
  final VoidCallback onSignatureLink;
  final VoidCallback onResetSignature;
  final VoidCallback onStamps;

  @override
  Widget build(BuildContext context) {
    final String roleKey = a.adminRole.toUpperCase();
    final String levelLabel =
        kLevelCodeLabels[a.schoolLevelCode.toUpperCase()] ?? a.schoolLevelCode;
    final ({String label, Color bg, Color fg}) track = hrTrackBadge(a.trackCode);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: a.isActive
              ? HelmPalette.borderLight
              : HelmPalette.borderLight.withValues(alpha: 0.6),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: HelmPalette.navySite.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(_roleIcons[roleKey] ?? Icons.badge_outlined,
                size: 15, color: HelmPalette.navySite),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // ── POSTE ──
                Text(
                  roleLabel,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                const SizedBox(height: 3),
                Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    HrStatusBadge(label: levelLabel, bg: const Color(0xFFDBEAFE), fg: HelmPalette.navy800),
                    if (a.isActive)
                      HrStatusBadge(label: track.label, bg: track.bg, fg: track.fg),
                    if (a.isActive)
                      HrStatusBadge(
                          label: 'Actif',
                          bg: const Color(0xFFDCFCE7),
                          fg: const Color(0xFF166534))
                    else
                      HrStatusBadge(
                          label: 'Inactif',
                          bg: const Color(0xFFF1F5F9),
                          fg: const Color(0xFF475569)),
                  ],
                ),
                const SizedBox(height: 6),
                // ── TITULAIRE ──
                Text(
                  '${a.staffName ?? 'Non affecté'}${(a.staffEmail ?? '').isNotEmpty ? ' · ${a.staffEmail}' : ''}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
                if (hasUserAccount == false && a.staffId != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: HrStatusBadge(
                        label: 'Sans identifiants',
                        bg: const Color(0xFFFEF3C7),
                        fg: const Color(0xFF92400E)),
                  ),
                const SizedBox(height: 6),
                // ── PÉRIODE ──
                Text(
                  a.endDate != null && a.endDate!.isNotEmpty
                      ? 'Du ${hrDate(a.startDate)} au ${hrDate(a.endDate)}'
                      : 'Du ${hrDate(a.startDate)} — en cours',
                  style: const TextStyle(
                    fontSize: 9.5,
                    color: HelmPalette.graphite500,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                // ── SIGNATURE (aperçu ou lien) ──
                if (signature != null && signature!.hasSignature && signatureBytes != null)
                  Row(
                    children: <Widget>[
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: HelmPalette.borderLight),
                        ),
                        child: Image.memory(
                          signatureBytes!,
                          height: 34,
                          fit: BoxFit.contain,
                          errorBuilder: (_, __, ___) =>
                              const SizedBox(width: 40, height: 34),
                        ),
                      ),
                      const SizedBox(width: 8),
                      HrActionChip(
                        label: 'Réinitialiser',
                        icon: Icons.refresh_outlined,
                        onTap: busy ? () {} : onResetSignature,
                      ),
                    ],
                  )
                else if (a.isActive)
                  HrActionChip(
                    label: 'Lien signature',
                    icon: Icons.draw_outlined,
                    onTap: busy ? () {} : onSignatureLink,
                  )
                else
                  Text(
                    'Aucune signature pour ce poste',
                    style: TextStyle(
                      fontSize: 9.5,
                      color: HelmPalette.graphite500.withValues(alpha: 0.7),
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                const SizedBox(height: 8),
                // ── ACTIONS ──
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    HrActionChip(
                        label: 'Modifier',
                        icon: Icons.edit_outlined,
                        onTap: busy ? () {} : onEdit),
                    HrActionChip(
                        label: 'Identifiants',
                        icon: Icons.mark_email_unread_outlined,
                        onTap: busy || a.staffId == null ? () {} : onSendCredentials),
                    HrActionChip(
                        label: 'Vérifier connexion',
                        icon: Icons.verified_user_outlined,
                        onTap: busy || a.staffId == null ? () {} : onCheckCredentials),
                    HrActionChip(
                        label: 'Cachet',
                        icon: Icons.approval_outlined,
                        onTap: busy ? () {} : onStamps),
                    HrActionChip(
                      label: a.isActive ? 'Désactiver' : 'Réactiver',
                      icon: a.isActive
                          ? Icons.archive_outlined
                          : Icons.restore_outlined,
                      danger: a.isActive,
                      onTap: busy ? () {} : onToggle,
                    ),
                    HrActionChip(
                        label: 'Supprimer',
                        icon: Icons.delete_outline,
                        danger: true,
                        onTap: busy ? () {} : onDelete),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile enseignant (Équipe enseignante — avatar initiales, niveau, pistes).
// ─────────────────────────────────────────────────────────────────────────────
class _TeacherTile extends StatelessWidget {
  const _TeacherTile({
    required this.teacher,
    required this.bilingual,
    required this.busy,
    required this.onEdit,
    required this.onRemove,
    required this.onToggleLanguage,
  });

  final HrStaffRow teacher;
  final bool bilingual;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onRemove;
  final ValueChanged<String> onToggleLanguage;

  @override
  Widget build(BuildContext context) {
    final bool assigned =
        teacher.schoolLevelId != null && teacher.schoolLevelId!.isNotEmpty;
    final List<String> langs = teacher.assignedLanguages.isEmpty
        ? const <String>['FR']
        : teacher.assignedLanguages;
    final String initials =
        '${teacher.firstName.isNotEmpty ? teacher.firstName[0] : ''}'
        '${teacher.lastName.isNotEmpty ? teacher.lastName[0] : ''}';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: assigned ? const Color(0xFFECFDF5).withValues(alpha: 0.35) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: assigned
              ? const Color(0xFFA7F3D0)
              : HelmPalette.borderLight,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: assigned
                  ? const Color(0xFFD1FAE5)
                  : HelmPalette.mist,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              initials.toUpperCase(),
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: assigned ? const Color(0xFF065F46) : HelmPalette.graphite500,
              ),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  teacher.fullName.isEmpty ? '—' : teacher.fullName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  '${teacher.position ?? 'Poste non précisé'}'
                  '${assigned ? ' · ${teacher.schoolLevelName ?? 'niveau affecté'}' : ' · non affecté'}'
                  '${teacher.hasUserAccount ? '' : ' · sans identifiants'}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 6),
                if (bilingual)
                  Wrap(
                    spacing: 5,
                    runSpacing: 5,
                    children: <Widget>[
                      for (final String lang in const <String>['FR', 'EN'])
                        _TrackToggleChip(
                          label: lang,
                          active: langs.contains(lang),
                          onTap: busy ? () {} : () => onToggleLanguage(lang),
                        ),
                    ],
                  ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    HrActionChip(
                        label: 'Modifier',
                        icon: Icons.edit_outlined,
                        onTap: busy ? () {} : onEdit),
                    HrActionChip(
                        label: 'Retirer',
                        icon: Icons.person_remove_outlined,
                        danger: true,
                        onTap: busy || !assigned ? () {} : onRemove),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Chip bascule de piste linguistique (FR/EN) — actif = pastille colorée.
class _TrackToggleChip extends StatelessWidget {
  const _TrackToggleChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active
          ? (label == 'EN'
              ? const Color(0xFFEDE9FE)
              : const Color(0xFFFEF9C3))
          : Colors.white,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: active
                  ? (label == 'EN'
                      ? const Color(0xFFC4B5FD)
                      : const Color(0xFFFDE047))
                  : HelmPalette.borderLight,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.public, size: 12,
                  color: active
                      ? (label == 'EN'
                          ? const Color(0xFF5B21B6)
                          : const Color(0xFF854D0E))
                      : HelmPalette.graphite500),
              const SizedBox(width: 5),
              Text(
                label == 'EN' ? 'Anglophone (EN)' : 'Francophone (FR)',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                  color: active
                      ? (label == 'EN'
                          ? const Color(0xFF5B21B6)
                          : const Color(0xFF854D0E))
                      : HelmPalette.graphite500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile cachet officiel d'un niveau (aperçus circulaire + rectangulaire).
// ─────────────────────────────────────────────────────────────────────────────
class _StampTile extends StatelessWidget {
  const _StampTile({
    required this.stamp,
    required this.busy,
    required this.circularBytes,
    required this.rectangularBytes,
    required this.onGenerate,
  });

  final HrStampRow stamp;
  final bool busy;
  final Uint8List? circularBytes;
  final Uint8List? rectangularBytes;
  final VoidCallback onGenerate;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: HelmPalette.goldSite.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.approval_outlined,
                    size: 14, color: HelmPalette.navySite),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  stamp.educationLevelId == null
                      ? 'Global (établissement)'
                      : (stamp.educationLevelName ?? 'Niveau'),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              HrActionChip(
                label: stamp.hasCircular || stamp.hasRectangular
                    ? 'Régénérer'
                    : 'Générer',
                icon: Icons.refresh_outlined,
                onTap: busy ? () {} : onGenerate,
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (!stamp.hasCircular && !stamp.hasRectangular)
            Text(
              'Aucun cachet pour ce niveau — générez-les (le profil d\u2019identité '
              'de l\u2019école doit être renseigné).',
              style: const TextStyle(
                fontSize: 10,
                color: HelmPalette.graphite500,
                height: 1.4,
              ),
            )
          else
            Row(
              children: <Widget>[
                if (circularBytes != null)
                  _StampPreview(bytes: circularBytes!, label: 'Circulaire'),
                if (rectangularBytes != null) ...<Widget>[
                  const SizedBox(width: 8),
                  _StampPreview(bytes: rectangularBytes!, label: 'Rectangulaire'),
                ],
                if (circularBytes == null && rectangularBytes == null)
                  const Expanded(
                    child: Text(
                      'Aperçu en cours de chargement…',
                      style: TextStyle(
                          fontSize: 9.5, color: HelmPalette.graphite500),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _StampPreview extends StatelessWidget {
  const _StampPreview({required this.bytes, required this.label});

  final Uint8List bytes;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            height: 62,
            width: double.infinity,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Image.memory(
              bytes,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: const TextStyle(
                fontSize: 8.5, color: HelmPalette.graphite500),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Section accréditations — sélecteur de staff + chips modules + récapitulatif.
// ─────────────────────────────────────────────────────────────────────────────
class _AccreditationSection extends StatefulWidget {
  const _AccreditationSection({
    required this.staff,
    required this.overview,
    required this.busy,
    required this.onToggle,
  });

  final List<HrStaff> staff;
  final List<Map<String, dynamic>> overview;
  final bool busy;
  final void Function(String staffId, String module, bool granted) onToggle;

  @override
  State<_AccreditationSection> createState() => _AccreditationSectionState();
}

class _AccreditationSectionState extends State<_AccreditationSection> {
  String? _staffId;

  Set<String> _grantedFor(String staffId) {
    final Set<String> out = <String>{};
    for (final Map<String, dynamic> row in widget.overview) {
      if ('${row['staffId'] ?? ''}' == staffId) out.add('${row['module'] ?? ''}');
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    // Vue groupée : staffId → modules accordés (récapitulatif).
    final Map<String, ({String label, Set<String> modules})> grouped =
        <String, ({String label, Set<String> modules})>{};
    for (final Map<String, dynamic> row in widget.overview) {
      final String sid = '${row['staffId'] ?? ''}';
      final String label =
          '${row['firstName'] ?? ''} ${row['lastName'] ?? ''}'.trim();
      final Set<String> mods =
          grouped[sid]?.modules ?? <String>{};
      mods.add('${row['module'] ?? ''}');
      grouped[sid] = (label: label.isEmpty ? '—' : label, modules: mods);
    }
    final Set<String> granted = _grantedFor(_staffId ?? '');
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFDDD6FE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          HrSelectField(
            label: 'Membre du personnel',
            value: _staffId,
            options: widget.staff
                .map((HrStaff s) => (
                      s.id,
                      '${s.fullName.isEmpty ? 'Collaborateur' : s.fullName}'
                      '${(s.position ?? '').isNotEmpty ? ' — ${s.position}' : ''}'
                    ))
                .toList(),
            onChanged: (String? v) => setState(() => _staffId = v),
          ),
          Text(
            'MODULES À DÉBLOQUER',
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w900,
              color: HelmPalette.graphite500,
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(height: 8),
          if (_staffId == null || _staffId!.isEmpty)
            Text(
              'Sélectionnez d\u2019abord un membre du personnel.',
              style: TextStyle(
                fontSize: 10.5,
                fontStyle: FontStyle.italic,
                color: HelmPalette.graphite500.withValues(alpha: 0.8),
              ),
            )
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                for (final (String, String) m in kAccreditationModules)
                  _AccreditationChip(
                    label: m.$2,
                    granted: granted.contains(m.$1),
                    onTap: widget.busy
                        ? () {}
                        : () => widget.onToggle(_staffId!, m.$1, granted.contains(m.$1)),
                  ),
              ],
            ),
          if (granted.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              '${granted.length} module(s) accordé(s) à ce membre.',
              style: const TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: Color(0xFF6D28D9),
              ),
            ),
          ],
          if (grouped.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            const Divider(color: HelmPalette.borderLight, height: 16),
            Text(
              'ACCRÉDITATIONS ACTIVES (${widget.overview.length})',
              style: const TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w900,
                color: HelmPalette.graphite500,
                letterSpacing: 1.1,
              ),
            ),
            const SizedBox(height: 6),
            for (final MapEntry<String, ({String label, Set<String> modules})> e
                in grouped.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            e.value.label,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: HelmPalette.graphite900,
                            ),
                          ),
                          Text(
                            e.value.modules
                                .map((String m) =>
                                    kAccreditationModules
                                        .where(((String, String) x) => x.$1 == m)
                                        .map(((String, String) x) => x.$2)
                                        .firstOrNull ??
                                    m)
                                .join(' · '),
                            style: const TextStyle(
                              fontSize: 9.5,
                              color: Color(0xFF6D28D9),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// Chip module accréditable (actif = violet plein, miroir web L2504-2531).
class _AccreditationChip extends StatelessWidget {
  const _AccreditationChip({
    required this.label,
    required this.granted,
    required this.onTap,
  });

  final String label;
  final bool granted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: granted ? const Color(0xFF7C3AED) : Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: granted ? const Color(0xFF7C3AED) : HelmPalette.borderLight,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                granted ? Icons.check_circle : Icons.add_circle_outline,
                size: 13,
                color: granted ? Colors.white : HelmPalette.graphite500,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: granted ? Colors.white : HelmPalette.graphite700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « affectation administrative » ENRICHIE (POST/PUT
// staff-admin-assignments) — miroir du modal web L2586-2910 :
// poste, staff, fonction personnalisée, piste linguistique (si bilingue),
// période (début/fin), signature (4 voies), envoi d'identifiants.
// ─────────────────────────────────────────────────────────────────────────────

/// Effets annexes du modal d'affectation (signature + identifiants).
class _AssignmentExtras {
  const _AssignmentExtras({
    required this.functionLabel,
    required this.signatureMode,
    this.signatureDataUrl,
    required this.sendCredentials,
  });

  final String functionLabel;
  final String signatureMode; // none | official | draw | upload
  final String? signatureDataUrl;
  final bool sendCredentials;
}

class _AssignmentFormSheet extends StatefulWidget {
  const _AssignmentFormSheet({
    required this.staff,
    required this.yearId,
    required this.onSubmit,
    required this.bilingual,
    required this.api,
    required this.levelIdForUnit,
    this.assignment,
  });

  final List<HrStaff> staff;
  final String? yearId;
  final HrAssignmentRow? assignment;
  final bool bilingual;
  final HrAdministrationApi? api;
  final String? Function(String unit) levelIdForUnit;
  final Future<void> Function(Map<String, dynamic> payload, _AssignmentExtras extras)
      onSubmit;

  @override
  State<_AssignmentFormSheet> createState() => _AssignmentFormSheetState();
}

class _AssignmentFormSheetState extends State<_AssignmentFormSheet> {
  final ImagePicker _picker = ImagePicker();
  final GlobalKey<SignaturePadState> _padKey = GlobalKey<SignaturePadState>();

  late String _role =
      widget.assignment == null ? 'DIRECTEUR' : widget.assignment!.adminRole;
  // ⭐ 2026-12-09 — ISOLATION DES DONNÉES : plus de défaut « ALL » — le défaut
  //    « Tous les niveaux » créait des affectations administratives ALL qui
  //    ouvraient le périmètre de données (élève/finance/pédagogie/examens) à
  //    TOUS les niveaux — fuite rapportée (secrétaire comptable du secondaire
  //    voyant les classes primaire/maternel). Le niveau doit être choisi
  //    explicitement (deuxième option du formulaire, pas un défaut caché).
  late String _level = widget.assignment == null
      ? 'SEC'
      : widget.assignment!.schoolLevelCode;
  String? _staffId;
  // ⭐ Parité web (formulaire enrichi) :
  late final TextEditingController _functionLabel = TextEditingController(
      text: widget.assignment == null
          ? ''
          : (widget.staff
                  .where((HrStaff s) => s.id == widget.assignment!.staffId)
                  .map((HrStaff s) => s.position ?? '')
                  .firstOrNull ??
              ''));
  late String _language = widget.bilingual
      ? (widget.assignment?.trackCode ?? 'NONE')
      : 'NONE';
  late final TextEditingController _startDate = TextEditingController(
      text: widget.assignment?.startDate == null
          ? ''
          : widget.assignment!.startDate!.substring(0, 10));
  late final TextEditingController _endDate = TextEditingController(
      text: widget.assignment?.endDate == null
          ? ''
          : widget.assignment!.endDate!.substring(0, 10));
  late String _signatureMode = 'none'; // none | official | draw | upload
  String? _signatureDataUrl;
  bool _sendCredentials = true;
  bool _generatingSignature = false;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // La fiche du promoteur figure aussi dans la liste (le web l'auto-crée).
    for (final HrStaff s in widget.staff) {
      if (s.roleType.toUpperCase() == 'PROMOTEUR') {
        _staffId ??= s.id;
        break;
      }
    }
    if (widget.assignment != null) {
      _staffId = widget.assignment!.staffId ?? _staffId;
    }
  }

  HrStaff? get _selectedStaff =>
      widget.staff.where((HrStaff s) => s.id == _staffId).firstOrNull;

  String get _effectiveRoleLabel {
    final String custom = _functionLabel.text.trim();
    if (custom.isNotEmpty) return custom;
    return hrAdminRoleLabelFor(_role, _selectedStaff?.gender);
  }

  // ── « Générer signature officielle » (bouton du modal web L2745-2758) ──
  Future<void> _generateOfficialSignature() async {
    if (widget.api == null || _selectedStaff == null) {
      setState(() => _error = 'Sélectionnez d\u2019abord un membre du personnel.');
      return;
    }
    setState(() {
      _generatingSignature = true;
      _error = null;
    });
    try {
      await widget.api!.signatureGenerate(
        role: _effectiveRoleLabel,
        holderFirstName: _selectedStaff!.firstName,
        holderLastName: _selectedStaff!.lastName,
        educationLevelId: widget.levelIdForUnit(_level),
      );
      if (mounted) {
        hrToast(context,
            'Signature officielle générée pour ${_selectedStaff!.fullName} — '
            'elle sera appliquée aux documents de ce poste.');
        setState(() {
          _signatureMode = 'official';
          _generatingSignature = false;
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _generatingSignature = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _generatingSignature = false);
    }
  }

  // ── Téléverser une image de signature (galerie → JPEG/PNG data URL) ──
  Future<void> _pickSignatureImage() async {
    try {
      final XFile? file = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 900,
        imageQuality: 85,
      );
      if (file == null) return;
      final List<int> bytes = await file.readAsBytes();
      if (!mounted) return;
      setState(() {
        _signatureMode = 'upload';
        _signatureDataUrl = 'data:image/jpeg;base64,${base64Encode(bytes)}';
      });
    } catch (_) {
      if (mounted) {
        hrToast(context, 'Impossible de lire l\u2019image sélectionnée.', error: true);
      }
    }
  }

  // ── Dessiner sur le pad (miroir SignatureCanvas web) ──
  Future<void> _captureDrawnSignature() async {
    final String? dataUrl = await _padKey.currentState?.exportDataUrl();
    if (dataUrl == null) {
      hrToast(context, 'Dessinez la signature avant de valider.', error: true);
      return;
    }
    if (!mounted) return;
    setState(() {
      _signatureMode = 'draw';
      _signatureDataUrl = dataUrl;
    });
    hrToast(context, 'Signature capturée — elle sera enregistrée avec l\u2019affectation.');
  }

  Future<void> _submit() async {
    if (widget.assignment == null && (_staffId == null || _staffId!.isEmpty)) {
      setState(() => _error = 'Sélectionnez le collaborateur à affecter.');
      return;
    }
    if (widget.yearId == null || widget.yearId!.isEmpty) {
      setState(() => _error =
          'Aucune année académique active — sélectionnez votre établissement.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final Map<String, dynamic> payload = <String, dynamic>{
        if (widget.assignment == null) 'staffId': _staffId,
        'adminRole': _role,
        'schoolLevelCode': _level,
        'academicYearId': widget.yearId,
        // ⭐ Piste linguistique (Filtre Rôles × Pistes × Niveaux — D1) :
        //    code 'FR'/'EN' résolu serveur ; null = les deux pistes.
        if (widget.bilingual && _language != 'NONE') 'academicTrackCode': _language,
        if (_startDate.text.trim().isNotEmpty) 'startDate': _startDate.text.trim(),
        if (_endDate.text.trim().isNotEmpty) 'endDate': _endDate.text.trim(),
      };
      await widget.onSubmit(
        payload,
        _AssignmentExtras(
          functionLabel: _functionLabel.text,
          signatureMode: _signatureMode,
          signatureDataUrl: _signatureDataUrl,
          sendCredentials: _sendCredentials,
        ),
      );
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur lors de l\u2019enregistrement de l\u2019affectation.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final HrStaff? selected = _selectedStaff;
    return HrSheetShell(
      title: widget.assignment == null
          ? 'Affecter un poste administratif'
          : 'Modifier l\u2019affectation',
      subtitle: 'Poste + niveau + période — base des cachets et signatures officiels',
      submitLabel: widget.assignment == null ? 'Affecter' : 'Enregistrer',
      submitIcon: Icons.admin_panel_settings_outlined,
      loading: _loading,
      onSubmit: _submit,
      children: <Widget>[
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(_error!,
                style: const TextStyle(
                    fontSize: 11.5,
                    color: HelmPalette.crimson600,
                    fontWeight: FontWeight.w700)),
          ),
        if (widget.assignment == null)
          HrSelectField(
            label: 'Membre du personnel',
            value: _staffId,
            options: widget.staff
                .map((HrStaff s) => (
                      s.id,
                      '${s.fullName.isEmpty ? 'Collaborateur' : s.fullName}'
                      '${(s.position ?? '').isNotEmpty ? ' (${s.position})' : ''}'
                      '${s.roleType.toUpperCase() == 'PROMOTEUR' ? ' (promoteur)' : ''}'
                      '${(s.email ?? '').isNotEmpty ? ' — ${s.email}' : ''}'
                    ))
                .toList(),
            onChanged: (String? v) => setState(() {
              _staffId = v;
              // Auto-remplissage de la fonction (miroir web handleStaffSelect).
              final HrStaff? staff =
                  widget.staff.where((HrStaff s) => s.id == v).firstOrNull;
              if (staff != null && _functionLabel.text.trim().isEmpty &&
                  (staff.position ?? '').isNotEmpty) {
                _functionLabel.text = staff.position!;
              }
            }),
          ),
        HrSelectField(
          label: 'Poste administratif',
          value: _role,
          options: kAdminRoleLabels.entries
              .map((MapEntry<String, String> e) => (e.key, e.value))
              .toList(),
          onChanged: (String? v) => setState(() => _role = v ?? 'DIRECTEUR'),
        ),
        HrSelectField(
          label: 'Niveau administré',
          value: _level,
          options: kLevelCodeLabels.entries
              .map((MapEntry<String, String> e) => (e.key, e.value))
              .toList(),
          onChanged: (String? v) => setState(() => _level = v ?? 'SEC'),
        ),
        if (widget.assignment == null && _level == 'ALL')
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '« Tous les niveaux » ouvre le périmètre de données (élèves, '
              'finances, pédagogie, examens) de TOUTE l\'école à ce poste — '
              'à n\'utiliser que pour un directeur général.',
              style: TextStyle(
                fontSize: 10,
                color: HelmPalette.amber.withValues(alpha: 0.95),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        // ── Fonction personnalisée (miroir web « Fonction (libellé
        //    personnalisé) » L2683-2694) ──
        HrField(
          label: 'Fonction (libellé personnalisé)',
          controller: _functionLabel,
          hint: 'Laisser vide pour utiliser le libellé par défaut',
        ),
        if (widget.bilingual)
          HrSelectField(
            label: 'Piste linguistique',
            value: _language,
            options: const <(String, String)>[
              ('NONE', 'Les deux pistes (bi-piste)'),
              ('FR', 'Francophone (FR)'),
              ('EN', 'Anglophone (EN)'),
            ],
            onChanged: (String? v) => setState(() => _language = v ?? 'NONE'),
          ),
        if (widget.bilingual)
          Padding(
            padding: const EdgeInsets.only(top: 0, bottom: 10),
            child: Text(
              'Verrouille le périmètre du poste : un titulaire piste FR ne voit '
              'que les données francophones, piste EN que l\u2019anglophone.',
              style: TextStyle(
                fontSize: 9.5,
                color: HelmPalette.graphite500.withValues(alpha: 0.9),
                height: 1.4,
              ),
            ),
          ),
        // ── Période (miroir web « Date de début / Date de fin » L2717-2737) ──
        HrDateField(
          label: 'Date de début',
          controller: _startDate,
          initialDate: DateTime.now(),
        ),
        HrDateField(label: 'Date de fin (optionnel)', controller: _endDate),
        // ── Signature (miroir web section Signature L2739-2845) ──
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 8),
          child: Row(
            children: <Widget>[
              const Expanded(
                child: Text(
                  'SIGNATURE DU POSTE',
                  style: TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.graphite500,
                    letterSpacing: 1.1,
                  ),
                ),
              ),
              InkWell(
                onTap: _generatingSignature ? null : _generateOfficialSignature,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                  decoration: BoxDecoration(
                    color: HelmPalette.navySite.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      _generatingSignature
                          ? const SizedBox(
                              width: 11,
                              height: 11,
                              child: CircularProgressIndicator(strokeWidth: 1.6))
                          : const Icon(Icons.edit_note,
                              size: 13, color: HelmPalette.navySite),
                      const SizedBox(width: 5),
                      const Text(
                        'Générer signature officielle',
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: HelmPalette.navySite,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            _SignatureModeChip(
              label: 'Aucune',
              icon: Icons.not_interested,
              active: _signatureMode == 'none',
              onTap: () => setState(() {
                _signatureMode = 'none';
                _signatureDataUrl = null;
              }),
            ),
            _SignatureModeChip(
              label: 'Téléverser PNG',
              icon: Icons.upload_file,
              active: _signatureMode == 'upload',
              onTap: _pickSignatureImage,
            ),
            _SignatureModeChip(
              label: 'Dessiner',
              icon: Icons.gesture,
              active: _signatureMode == 'draw',
              onTap: () => setState(() => _signatureMode = 'draw'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_signatureMode == 'none')
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'Optionnel — générez une signature officielle (bouton ci-dessus), '
              'téléversez une image ou dessinez la signature du titulaire.',
              style: TextStyle(
                fontSize: 9.5,
                fontStyle: FontStyle.italic,
                color: HelmPalette.graphite500.withValues(alpha: 0.8),
              ),
            ),
          ),
        if (_signatureMode == 'upload' && _signatureDataUrl != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: const Icon(Icons.check_circle,
                      size: 15, color: Color(0xFF16A34A)),
                ),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Image de signature chargée — elle sera enregistrée à la '
                    'soumission.',
                    style: TextStyle(fontSize: 10, color: Color(0xFF065F46)),
                  ),
                ),
                HrActionChip(
                  label: 'Effacer',
                  icon: Icons.cleaning_services_outlined,
                  danger: true,
                  onTap: () => setState(() {
                    _signatureMode = 'none';
                    _signatureDataUrl = null;
                  }),
                ),
              ],
            ),
          ),
        if (_signatureMode == 'draw')
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: HelmPalette.borderInput),
            ),
            child: Column(
              children: <Widget>[
                SignaturePad(key: _padKey),
                const SizedBox(height: 6),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _captureDrawnSignature,
                    icon: const Icon(Icons.check, size: 15),
                    label: const Text('Valider le dessin',
                        style: TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
          ),
        if ((_signatureMode == 'draw' || _signatureMode == 'upload') &&
            _signatureDataUrl != null &&
            (selected?.email ?? '').isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'Le titulaire n\u2019a pas d\u2019email : le dessin/l\u2019image sera '
              'demandé par un lien (sinon générez la signature officielle).',
              style: TextStyle(
                fontSize: 9.5,
                color: HelmPalette.amber.withValues(alpha: 0.95),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        // ── Envoi des identifiants (miroir web checkbox L2848-2871) ──
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _sendCredentials
                ? HelmPalette.navySite.withValues(alpha: 0.05)
                : HelmPalette.mist.withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: _sendCredentials
                  ? HelmPalette.navySite.withValues(alpha: 0.25)
                  : HelmPalette.borderLight,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Switch(
                value: _sendCredentials,
                onChanged: (bool v) => setState(() => _sendCredentials = v),
                activeColor: HelmPalette.navySite,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      'Envoyer les identifiants de connexion',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite900,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Crée un compte User avec un mot de passe temporaire et '
                      'envoie un email au titulaire (identifiant + mot de passe '
                      '+ lien du portail école).',
                      style: const TextStyle(
                        fontSize: 9.5,
                        color: HelmPalette.graphite500,
                        height: 1.4,
                      ),
                    ),
                    if ((selected?.email ?? '').isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          'Ce membre n\u2019a pas d\u2019email — l\u2019envoi sera ignoré.',
                          style: TextStyle(
                            fontSize: 9.5,
                            color: HelmPalette.amber.withValues(alpha: 0.95),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Chip de mode de signature (Aucune / Téléverser / Dessiner).
class _SignatureModeChip extends StatelessWidget {
  const _SignatureModeChip({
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
    return Material(
      color: active ? HelmPalette.navySite : Colors.white,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: active ? HelmPalette.navySite : HelmPalette.borderLight,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon,
                  size: 13,
                  color: active ? Colors.white : HelmPalette.graphite500),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: active ? Colors.white : HelmPalette.graphite700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « affecter un enseignant » (équipe enseignante) — staff quelconque
// (même un comptable peut enseigner), niveau, poste, pistes si bilingue.
// ─────────────────────────────────────────────────────────────────────────────
class _TeacherAssignSheet extends StatefulWidget {
  const _TeacherAssignSheet({
    required this.staff,
    required this.levels,
    required this.bilingual,
    required this.onSubmit,
  });

  final List<HrStaff> staff;
  final List<HrLevelRow> levels;
  final bool bilingual;
  final Future<void> Function(
      HrStaff staff, String? levelId, String? position, List<String> languages) onSubmit;

  @override
  State<_TeacherAssignSheet> createState() => _TeacherAssignSheetState();
}

class _TeacherAssignSheetState extends State<_TeacherAssignSheet> {
  String? _staffId;
  String? _levelId;
  final TextEditingController _position = TextEditingController();
  List<String> _languages = <String>['FR'];
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    final HrStaff? staff =
        widget.staff.where((HrStaff s) => s.id == _staffId).firstOrNull;
    if (staff == null) {
      setState(() => _error = 'Sélectionnez un membre du personnel.');
      return;
    }
    if (_levelId == null || _levelId!.isEmpty) {
      setState(() => _error = 'Sélectionnez le niveau scolaire.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(staff, _levelId, _position.text.trim(),
          widget.bilingual ? _languages : const <String>[]);
      if (mounted) Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur lors de l\u2019affectation de l\u2019enseignant.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Affecter un enseignant',
      subtitle: 'Un enseignant ou un personnel administratif qui enseigne aussi',
      submitLabel: 'Affecter',
      submitIcon: Icons.graduation_cap_outlined,
      loading: _loading,
      onSubmit: _submit,
      children: <Widget>[
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(_error!,
                style: const TextStyle(
                    fontSize: 11.5,
                    color: HelmPalette.crimson600,
                    fontWeight: FontWeight.w700)),
          ),
        HrSelectField(
          label: 'Membre du personnel',
          value: _staffId,
          options: widget.staff
              .map((HrStaff s) => (
                    s.id,
                    '${s.fullName.isEmpty ? 'Collaborateur' : s.fullName}'
                    '${(s.position ?? '').isNotEmpty ? ' (${s.position})' : ''}'
                    '${s.roleType.toUpperCase() != 'TEACHER' ? ' — ${kRoleTypeLabels[s.roleType.toUpperCase()] ?? s.roleType}' : ''}'
                  ))
              .toList(),
          onChanged: (String? v) => setState(() => _staffId = v),
        ),
        HrSelectField(
          label: 'Niveau scolaire',
          value: _levelId,
          options: widget.levels
              .map((HrLevelRow l) => (l.id, l.name))
              .toList(),
          onChanged: (String? v) => setState(() => _levelId = v),
        ),
        HrField(
          label: 'Poste / matière enseignée',
          controller: _position,
          hint: 'Ex. : Professeur de Mathématiques, Instituteur bilingue…',
        ),
        if (widget.bilingual) ...<Widget>[
          Text(
            'PISTES LINGUISTIQUES',
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w900,
              color: HelmPalette.graphite500,
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final String lang in const <String>['FR', 'EN'])
                _TrackToggleChip(
                  label: lang,
                  active: _languages.contains(lang),
                  onTap: () => setState(() {
                    if (_languages.contains(lang)) {
                      _languages = _languages
                          .where((String l) => l != lang)
                          .toList();
                    } else {
                      _languages = <String>[..._languages, lang];
                    }
                    if (_languages.isEmpty) _languages = <String>['FR'];
                  }),
                ),
            ],
          ),
          const SizedBox(height: 10),
        ],
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            'Le membre rejoint l\u2019équipe enseignante du niveau choisi — il '
            'reste visible dans l\u2019équipe administrative si un poste lui '
            'est aussi affecté (double rôle, comme sur le web).',
            style: const TextStyle(
              fontSize: 10,
              color: HelmPalette.graphite500,
              height: 1.45,
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « modifier l'affectation d'un enseignant » (niveau + poste + pistes).
// ─────────────────────────────────────────────────────────────────────────────
class _TeacherEditSheet extends StatefulWidget {
  const _TeacherEditSheet({
    required this.teacher,
    required this.levels,
    required this.bilingual,
    required this.onSubmit,
  });

  final HrStaffRow teacher;
  final List<HrLevelRow> levels;
  final bool bilingual;
  final Future<void> Function(String levelId, String position, List<String> languages)
      onSubmit;

  @override
  State<_TeacherEditSheet> createState() => _TeacherEditSheetState();
}

class _TeacherEditSheetState extends State<_TeacherEditSheet> {
  late String? _levelId = widget.teacher.schoolLevelId;
  late final TextEditingController _position =
      TextEditingController(text: widget.teacher.position ?? '');
  late List<String> _languages = widget.teacher.assignedLanguages.isEmpty
      ? <String>['FR']
      : List<String>.of(widget.teacher.assignedLanguages);
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_levelId == null || _levelId!.isEmpty) {
      setState(() => _error =
          'Sélectionnez un niveau scolaire — ou utilisez « Retirer » pour '
          'désaffecter l\u2019enseignant.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(
          _levelId!, _position.text.trim(), widget.bilingual ? _languages : const <String>[]);
      if (mounted) Navigator.of(context).pop();
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Erreur lors de la modification de l\u2019affectation.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Modifier l\u2019affectation',
      subtitle: widget.teacher.fullName,
      submitLabel: 'Enregistrer',
      submitIcon: Icons.edit_outlined,
      loading: _loading,
      onSubmit: _submit,
      children: <Widget>[
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(_error!,
                style: const TextStyle(
                    fontSize: 11.5,
                    color: HelmPalette.crimson600,
                    fontWeight: FontWeight.w700)),
          ),
        HrSelectField(
          label: 'Niveau scolaire',
          value: _levelId,
          options: widget.levels
              .map((HrLevelRow l) => (l.id, l.name))
              .toList(),
          onChanged: (String? v) => setState(() => _levelId = v),
        ),
        HrField(
          label: 'Poste / matière enseignée',
          controller: _position,
          hint: 'Ex. : Professeur de Français…',
        ),
        if (widget.bilingual) ...<Widget>[
          Text(
            'PISTES LINGUISTIQUES',
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w900,
              color: HelmPalette.graphite500,
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final String lang in const <String>['FR', 'EN'])
                _TrackToggleChip(
                  label: lang,
                  active: _languages.contains(lang),
                  onTap: () => setState(() {
                    if (_languages.contains(lang)) {
                      _languages = _languages
                          .where((String l) => l != lang)
                          .toList();
                    } else {
                      _languages = <String>[..._languages, lang];
                    }
                    if (_languages.isEmpty) _languages = <String>['FR'];
                  }),
                ),
            ],
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}

// ── Extension locale : premier élément ou null (aucune dépendance externe —
//    les collections Dart n'exposent pas ce helper). ──
extension _FirstOrNullExt<T> on Iterable<T> {
  T? get firstOrNull {
    final Iterator<T> it = iterator;
    if (it.moveNext()) return it.current;
    return null;
  }
}
