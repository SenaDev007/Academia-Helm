import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/auth/auth_controller.dart';
import '../../../core/constants/api_constants.dart';
import '../../../core/export/export_service.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'hr_recruitment_api.dart';
import 'hr_repository.dart';
import 'hr_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module RH — Onglet « Recrutement » (parité web RecruitmentWorkspace.tsx +
// TestQuestionnaireManager.tsx). Six sous-onglets miroir du web :
//   Offres d'emploi | Candidatures | Entretiens | Tests | Embauches |
//   Base de talents — avec le cockpit KPI conservé au-dessus.
// Endpoints consommés (NestJS, mêmes chemins que le web) :
//   • GET|POST|PUT|DELETE /hr/recruitment/jobs (+ /deactivate, /republish)
//   • GET|POST /hr/recruitment/candidates + DELETE :id
//   • GET|POST /hr/recruitment/applications + PUT :id/status + POST :id/reassign
//   • GET|POST /hr/recruitment/interviews + PUT :id[/validate] + DELETE :id
//   • GET|POST|PUT /hr/recruitment/questionnaires + PUT :id/publish
//     + POST :id/send + GET :id/responses
//   • GET /hr/recruitment/test-responses/:id + PUT :id/score
//   • GET|POST|DELETE /hr/recruitment/talent-pool[/:candidateId|:id]
//   • POST /hr/contracts + POST /hr/contracts/:id/resend-sign-email
//   • GET /departments, GET /settings/identity, GET /hr/staff
// ═══════════════════════════════════════════════════════════════════════════

// ─── Pipeline candidature : transitions valides (miroir VALID_TRANSITIONS
// backend recruitment.service.ts L25 + web RecruitmentWorkspace.tsx L224).
const Map<String, List<String>> kValidTransitions = <String, List<String>>{
  'NOUVEAU': <String>['EN_COURS', 'REJETÉ'],
  'EN_COURS': <String>['ENTRETIEN', 'TEST', 'REJETÉ'],
  'ENTRETIEN': <String>['TEST', 'ÉLIGIBLE', 'REJETÉ'],
  'TEST': <String>['ÉLIGIBLE', 'REJETÉ'],
  'ÉLIGIBLE': <String>['EMBAUCHÉ', 'REJETÉ'],
  'EMBAUCHÉ': <String>[],
  'REJETÉ': <String>[],
};

/// Libellés FR du pipeline (miroir STATUS_LABELS web L233).
const Map<String, String> kApplicationStatusLabels = <String, String>{
  'NOUVEAU': 'Nouveau',
  'EN_COURS': 'En cours',
  'ENTRETIEN': 'Entretien',
  'TEST': 'Test',
  'ÉLIGIBLE': 'Éligible',
  'EMBAUCHÉ': 'Embauché',
  'REJETÉ': 'Rejeté',
};

/// Badges de statut d'une offre d'emploi (couleurs miroir web L1433-1445 :
/// emerald pour PUBLIÉE, amber pour DÉSACTIVÉE, rouge FERMÉE, gris ARCHIVÉE).
final Map<String, ({String label, Color bg, Color fg})> kJobOfferStatusBadges =
    <String, ({String label, Color bg, Color fg})>{
  'PUBLIÉE': (label: 'Publiée', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'DÉSACTIVÉE': (label: 'Désactivée', bg: Color(0xFFFEF3C7), fg: Color(0xFFB45309)),
  'FERMÉE': (label: 'Fermée', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
  'ARCHIVÉE': (label: 'Archivée', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'BROUILLON': (label: 'Brouillon', bg: Color(0xFFDBEAFE), fg: HelmPalette.navy800),
};

/// Badges d'entretien (miroir web L2320-2335 : Planifié gris, En cours violet,
/// Terminé → Réussi emerald / Échoué rouge / En attente amber).
final Map<String, ({String label, Color bg, Color fg})> kInterviewStateBadges =
    <String, ({String label, Color bg, Color fg})>{
  'PLANIFIÉ': (label: 'Planifié', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
  'EN_COURS': (label: 'En cours', bg: Color(0xFFEDE9FE), fg: Color(0xFF6D28D9)),
  'TERMINÉ': (label: 'En attente', bg: Color(0xFFFEF3C7), fg: Color(0xFFB45309)),
  'TERMINÉ_RÉUSSI': (label: 'Réussi', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'TERMINÉ_ÉCHOUÉ': (label: 'Échoué', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
};

/// Badges de statut de questionnaire (miroir TestQuestionnaireManager L207).
final Map<String, ({String label, Color bg, Color fg})> kQuestionnaireStatusBadges =
    <String, ({String label, Color bg, Color fg})>{
  'PUBLISHED': (label: 'Publié', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'CLOSED': (label: 'Fermé', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
  'DRAFT': (label: 'Brouillon', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
};

/// Badges de statut de réponse à un questionnaire (miroir web L273).
final Map<String, ({String label, Color bg, Color fg})> kTestResponseStatusBadges =
    <String, ({String label, Color bg, Color fg})>{
  'SUBMITTED': (label: 'Soumis', bg: Color(0xFFDCFCE7), fg: Color(0xFF166534)),
  'IN_PROGRESS': (label: 'En cours', bg: Color(0xFFFEF3C7), fg: Color(0xFFB45309)),
  'EXPIRED': (label: 'Expiré', bg: Color(0xFFFFE4E6), fg: Color(0xFF9F1239)),
  'PENDING': (label: 'En attente', bg: Color(0xFFF1F5F9), fg: Color(0xFF475569)),
};

/// Libellés des types de document candidat (miroir web L2137-2145).
const Map<String, String> kCandidateDocLabels = <String, String>{
  'CV': 'Curriculum Vitae',
  'APPLICATION_LETTER': 'Lettre de demande d\u2019emploi',
  'COVER_LETTER': 'Lettre de Motivation',
  'RECOMMENDATION': 'Lettre de Recommandation',
  'DIPLOMA': 'Diplôme',
  'CERTIFICATE': 'Certificat',
  'OTHER': 'Autre document',
};

/// Types d'entretien (CreateInterviewDto — web L2415-2419).
const List<(String, String)> kInterviewTypeOptions = <(String, String)>[
  ('RH', 'Entretien RH'),
  ('TECHNIQUE', 'Entretien Technique'),
  ('DIRECTION', 'Entretien de Direction'),
  ('PEDAGOGIQUE', 'Entretien Pédagogique'),
];

/// Formats d'entretien (web L2424-2428).
const List<(String, String)> kInterviewFormatOptions = <(String, String)>[
  ('Visioconférence', 'Visioconférence'),
  ('Présentiel', 'Présentiel'),
  ('Téléphone', 'Téléphone'),
];

/// Types de questionnaire (web TestQuestionnaireManager L426-434).
const List<(String, String)> kQuestionnaireTypeOptions = <(String, String)>[
  ('Technique', 'Technique'),
  ('Pédagogique', 'Pédagogique'),
  ('RH / Psychotechnique', 'RH / Psycho'),
  ('Anglais', 'Anglais'),
  ('Compétences transverses', 'Comp. transverses'),
  ('Entretien RH', 'Entretien RH'),
];

/// Types de question (web TestQuestionnaireManager L487-492).
const List<(String, String)> kQuestionTypeOptions = <(String, String)>[
  ('SINGLE_CHOICE', 'QCM (choix unique)'),
  ('MULTIPLE_CHOICE', 'QCM (choix multiple)'),
  ('TRUE_FALSE', 'Vrai / Faux'),
  ('SHORT_TEXT', 'Texte court'),
  ('LONG_TEXT', 'Texte long'),
];

String? _asString(dynamic v) =>
    v == null ? null : (v is String ? (v.isEmpty ? null : v) : v.toString());

/// Convertit un entretien enrichi en item « legacy » (tuiles existantes).
HrRecruitmentItem _legacyInterviewItem(HrInterview i) => HrRecruitmentItem(
      id: i.id,
      title: i.type,
      staffName: i.candidateName ?? i.type,
      status: i.status,
      createdAt: i.date,
    );

class HrRecruitmentTab extends ConsumerStatefulWidget {
  const HrRecruitmentTab({super.key});

  @override
  ConsumerState<HrRecruitmentTab> createState() => _HrRecruitmentTabState();
}

class _HrRecruitmentTabState extends ConsumerState<HrRecruitmentTab> {
  HrRepository? _repo;
  HrRecruitmentRepository? _rrepo;
  bool _loading = true;
  List<HrRecruitmentItem> _jobs = const <HrRecruitmentItem>[];
  List<HrRecruitmentItem> _candidates = const <HrRecruitmentItem>[];
  List<HrRecruitmentItem> _interviews = const <HrRecruitmentItem>[];
  List<HrApplicationItem> _applications = const <HrApplicationItem>[];

  // ── Données enrichies (parité web) ──
  List<HrJobOffer> _jobOffers = const <HrJobOffer>[];
  List<HrCandidateProfile> _profiles = const <HrCandidateProfile>[];
  List<HrInterview> _interviewItems = const <HrInterview>[];
  List<HrTalentPoolEntry> _talents = const <HrTalentPoolEntry>[];
  List<HrQuestionnaire> _questionnaires = const <HrQuestionnaire>[];
  List<HrQuestionnaireResponse> _questionnaireResponses =
      const <HrQuestionnaireResponse>[];
  String? _expandedQuestionnaireId;
  List<String> _departments = const <String>[];
  List<HrStaff> _staff = const <HrStaff>[];
  String? _recruiterName;
  String? _defaultInterviewFormat;
  int _defaultInterviewDelayHr = 48;
  String _tenantAddress = '';

  // ── Navigation locale ──
  String _subTab = 'jobs';
  String _interviewFilter = 'TOUS';

  /// Seuil de score final pour l'éligibilité (web MIN_HIRE_SCORE L1305).
  static const int _minHireScore = 50;

  /// Sous-onglets (miroir web L1363-1370 : Offres | Candidatures | Entretiens
  /// | Tests | Embauches | Base de talents).
  static const List<(String, String, IconData)> _subTabs =
      <(String, String, IconData)>[
    ('jobs', 'Offres d\u2019emploi', Icons.work_outline),
    ('candidates', 'Candidatures', Icons.people_outline),
    ('interviews', 'Entretiens', Icons.calendar_month_outlined),
    ('tests', 'Tests', Icons.checklist_outlined),
    ('embauches', 'Embauches', Icons.badge_outlined),
    ('talent_pool', 'Base de talents', Icons.star_border),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final String? tenantId = hrTenantId(ref);
      if (tenantId == null || tenantId.isEmpty) {
        setState(() => _loading = false);
        return;
      }
      _repo ??= HrRepository(ref.read(apiClientProvider).dio);
      _rrepo ??= HrRecruitmentRepository(ref.read(apiClientProvider).dio);
      // Sources principales (pattern historique — échec silencieux).
      final List<HrRecruitmentItem> jobs =
          await _repo!.recruitmentJobs(tenantId);
      final List<HrRecruitmentItem> candidates =
          await _repo!.recruitmentCandidates(tenantId);
      final List<HrRecruitmentItem> interviews =
          await _repo!.recruitmentInterviews(tenantId);
      final List<HrApplicationItem> applications =
          await _repo!.recruitmentApplications(tenantId);
      // Données enrichies (miroir loadData web — chaque fetch est indépendant).
      final List<HrJobOffer> offers = await _rrepo!.jobs(tenantId);
      final List<HrCandidateProfile> profiles =
          await _rrepo!.candidates(tenantId);
      final List<HrInterview> interviewsFull =
          await _rrepo!.interviews(tenantId);
      final List<HrTalentPoolEntry> talents =
          await _rrepo!.talentPool(tenantId);
      final List<HrQuestionnaire> questionnaires =
          await _rrepo!.questionnaires(tenantId);
      if (!mounted) return;
      setState(() {
        _jobs = jobs;
        _candidates = candidates;
        _interviews = interviews;
        _applications = applications;
        _jobOffers = offers;
        _profiles = profiles;
        _interviewItems = interviewsFull;
        _talents = talents;
        _questionnaires = questionnaires;
        _loading = false;
      });
      await _loadContextData(tenantId);
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Contexte non critique (départements, staff, profil recruteur, adresse
  /// établissement) — chargé après l'affichage, échec silencieux.
  Future<void> _loadContextData(String tenantId) async {
    try {
      final List<String> departments = await _rrepo!.departmentNames();
      final List<HrStaff> staff = await _repo!.staff(tenantId);
      final Map<String, dynamic>? recruiter =
          await _rrepo!.recruiterProfile(tenantId);
      final Map<String, dynamic>? identity = await _rrepo!.tenantIdentity();
      if (!mounted) return;
      setState(() {
        _departments = departments;
        _staff = staff;
        if (recruiter != null && recruiter['isActive'] == true) {
          _recruiterName = _asString(recruiter['fullName']);
          _defaultInterviewFormat =
              _asString(recruiter['defaultInterviewFormat']);
          final dynamic delay = recruiter['defaultInterviewDelayHr'];
          _defaultInterviewDelayHr =
              delay is num && delay > 0 ? delay.toInt() : 48;
        }
        if (identity != null) {
          final List<String> parts = <String>[
            _asString(identity['address']) ?? '',
            _asString(identity['city']) ?? '',
            _asString(identity['department']) ?? '',
            identity['country'] == 'BJ' ? 'Bénin' : (_asString(identity['country']) ?? ''),
          ].where((String p) => p.isNotEmpty).toList();
          if (parts.isNotEmpty) _tenantAddress = parts.join(', ');
        }
      });
    } catch (_) {
      // Contexte optionnel — aucune erreur bloquante.
    }
  }

  void _fail(Object e) {
    if (mounted) {
      hrToast(context,
          e is ApiException ? e.message : 'L\'opération a échoué. Réessayez.',
          error: true);
    }
  }

  // ─── Sous-onglets ───────────────────────────────────────────────────────────

  List<HrCandidateProfile> get _eligibleCandidates =>
      _profiles.where((HrCandidateProfile c) => c.status == 'ÉLIGIBLE').toList();

  List<HrCandidateProfile> get _readyForHire => _profiles
      .where((HrCandidateProfile c) =>
          (c.status == 'ENTRETIEN' || c.status == 'TEST') &&
          c.finalScore >= _minHireScore)
      .toList();

  List<HrCandidateProfile> get _notRecommendedForHire => _profiles
      .where((HrCandidateProfile c) =>
          (c.status == 'ENTRETIEN' || c.status == 'TEST') &&
          c.finalScore < _minHireScore)
      .toList();

  List<HrCandidateProfile> get _hiredCandidates =>
      _profiles.where((HrCandidateProfile c) => c.status == 'EMBAUCHÉ').toList();

  int get _avgFinalScore => _profiles.isEmpty
      ? 0
      : (_profiles.fold<int>(0, (int s, HrCandidateProfile c) => s + c.finalScore) /
              _profiles.length)
          .round();

  int get _fraudAlerts => _profiles
      .where((HrCandidateProfile c) => c.risks != null && c.risks != 'Aucun')
      .length;

  HrJobOffer? _offerById(String? id) {
    if (id == null) return null;
    for (final HrJobOffer o in _jobOffers) {
      if (o.id == id) return o;
    }
    return null;
  }

  // ── Offres ──
  Future<void> _openJobSheet({HrRecruitmentItem? job, HrJobOffer? offer}) async {
    await hrShowSheet(
      context,
      builder: (_) => _JobFormSheet(
        job: job,
        offer: offer,
        departments: _departments,
        tenantAddress: _tenantAddress,
        onSubmit: (Map<String, dynamic> payload) async {
          final bool isEdit = job != null || offer != null;
          try {
            if (!isEdit) {
              await _rrepo!.createJob(payload);
              if (mounted) {
                hrToast(context, 'Offre d\u2019emploi créée avec succès !');
              }
            } else {
              final String id = offer?.id ?? job!.id;
              await _rrepo!.updateJob(id, payload);
              if (mounted) {
                hrToast(context, 'Offre d\u2019emploi modifiée avec succès !');
              }
            }
            if (mounted) Navigator.of(context).pop();
            _load();
          } on ApiException catch (e) {
            rethrow;
          } catch (e) {
            rethrow;
          }
        },
      ),
    );
  }

  Future<void> _jobLifecycle(HrRecruitmentItem job, {required bool republish}) async {
    if (republish) {
      final bool ok = await hrConfirm(
        context,
        title: 'Republicaliser cette offre ?',
        message: 'L\u2019offre sera republiée et redeviendra visible '
            'publiquement. La date de publication sera mise à jour.',
        confirmLabel: 'Republicaliser',
      );
      if (!ok) return;
      try {
        await _rrepo!.republishJob(job.id);
        if (mounted) hrToast(context, 'Offre republiée.');
        _load();
      } on ApiException catch (e) {
        _fail(e);
      } catch (e) {
        _fail(e);
      }
      return;
    }
    final bool ok = await hrConfirm(
      context,
      title: 'Désactiver cette offre ?',
      message: 'L\u2019offre sera désactivée et ne sera plus visible '
          'publiquement. Les candidatures existantes seront conservées.',
      confirmLabel: 'Désactiver',
      danger: true,
    );
    if (!ok) return;
    try {
      await _rrepo!.deactivateJob(job.id);
      if (mounted) hrToast(context, 'Offre désactivée.');
      _load();
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _deleteJob(HrRecruitmentItem job) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Supprimer cette offre ?',
      message: 'Cette offre et toutes ses candidatures seront définitivement '
          'supprimées. Les candidats associés ne seront pas supprimés, mais '
          'leurs candidatures le seront.',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    try {
      await _rrepo!.deleteJob(job.id);
      if (mounted) hrToast(context, 'Offre supprimée.');
      _load();
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  /// Partage de l'offre — miroir des boutons réseaux sociaux web L1475-1501
  /// (Facebook / X / LinkedIn / WhatsApp + copie du lien).
  Future<void> _shareJob(HrJobOffer offer) async {
    await hrShowSheet(
      context,
      builder: (_) => _JobShareSheet(offer: offer),
    );
  }

  // ── Candidatures : changement de statut (+ note de review) ──
  Future<void> _openStatusSheet(HrApplicationItem app) async {
    await hrShowSheet(
      context,
      builder: (_) => _ApplicationStatusSheet(
        application: app,
        onSubmit: (String status, String? review) async {
          await _repo!.updateApplicationStatus(app.id, status: status, review: review);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Candidature mise à jour : $status.');
          _load();
        },
      ),
    );
  }

  /// Fiche candidat complète à 6 onglets (miroir web L1900-2270).
  Future<void> _openCandidateSheet(HrCandidateProfile c) async {
    await hrShowSheet(
      context,
      builder: (_) => _CandidateDetailSheet(
        profile: c,
        jobs: <(String, String)>[
          for (final HrJobOffer j in _jobOffers) (j.id, j.title ?? 'Offre'),
        ],
        onRate: (int stars, String comment) async {
          await _rateCandidate(c, stars, comment);
        },
        onReassign: (HrCandidateApp app, String newJobId) async {
          await _reassignApplication(c, app, newJobId);
        },
        onDownloadDocument: (HrCandidateDoc doc) async {
          await _downloadDocument(c, doc);
        },
      ),
    );
  }

  /// Création manuelle d'un candidat (POST candidates + POST applications,
  /// miroir handleCreateCandidate web L705-745).
  Future<void> _openCandidateCreateSheet() async {
    await hrShowSheet(
      context,
      builder: (_) => _CandidateCreateSheet(
        jobs: _jobOffers,
        onSubmit: (Map<String, dynamic> candidatePayload, String? jobId,
            String initialStatus) async {
          final Map<String, dynamic>? created =
              await _rrepo!.createCandidate(candidatePayload);
          final String? candidateId = _asString(created?['id']);
          if (jobId != null && jobId.isNotEmpty && candidateId != null) {
            await _rrepo!.createApplication(<String, dynamic>{
              'jobId': jobId,
              'candidateId': candidateId,
              'status': initialStatus,
            });
          }
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Candidat enregistré avec succès !');
          _load();
        },
      ),
    );
  }

  /// Transitions de statut miroir du web (VALID_TRANSITIONS L224 + handlers
  /// L1750-1772 : EMBAUCHÉ → onglet Embauches, ÉLIGIBLE → confirmation,
  /// REJETÉ → confirmation).
  Future<void> _openCandidateTransition(HrCandidateProfile c) async {
    final String current = c.status;
    final List<String> next =
        kValidTransitions[current] ?? const <String>[];
    await hrShowSheet(
      context,
      builder: (_) => _ApplicationStatusSheet(
        application: HrApplicationItem(
          id: c.applicationId ?? c.id,
          candidateName: c.fullName,
          jobTitle: c.jobTitle,
          status: current,
        ),
        allowed: <(String, String)>[
          (current, kApplicationStatusLabels[current] ?? current),
          for (final String s in next) (s, kApplicationStatusLabels[s] ?? s),
        ],
        onSubmit: (String status, String? review) async {
          Navigator.of(context).pop();
          if (status == current && (review == null || review.isEmpty)) {
            return;
          }
          await _applyCandidateTransition(c, status, review);
        },
      ),
    );
  }

  Future<void> _applyCandidateTransition(
    HrCandidateProfile c,
    String status,
    String? review,
  ) async {
    if (status == 'EMBAUCHÉ') {
      setState(() => _subTab = 'embauches');
      hrToast(context,
          'Embauche : le contrat doit être signé par le recruteur avant la '
          'finalisation — finalisez depuis l\u2019onglet Embauches.');
      return;
    }
    if (status == 'ÉLIGIBLE') {
      await _declareEligible(c);
      return;
    }
    if (status == 'REJETÉ') {
      final bool ok = await hrConfirm(
        context,
        title: 'Rejeter ce candidat ?',
        message: 'Ce candidat sera marqué comme rejeté. Vous pourrez '
            'l\u2019ajouter à la base de talents par la suite.',
        confirmLabel: 'Rejeter',
        danger: true,
      );
      if (!ok) return;
    }
    try {
      await _rrepo!.updateApplicationStatus(c.applicationId ?? c.id,
          status: status, review: review);
      if (mounted) hrToast(context, 'Statut du candidat mis à jour !');
      _load();
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  /// ÉLIGIBLE = phase 1 de l'embauche en deux temps (miroir web
  /// handleDeclareEligible L1212-1241).
  Future<void> _declareEligible(HrCandidateProfile c) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Déclarer éligible ?',
      message: '${c.fullName} sera déclaré ÉLIGIBLE. Une fiche Personnel et '
          'un contrat brouillon (DRAFT) seront créés automatiquement. Aucun '
          'email ne sera envoyé au candidat à ce stade. Vous devrez préparer '
          'et signer le contrat avant de finaliser l\u2019embauche.',
      confirmLabel: 'Déclarer éligible',
    );
    if (!ok) return;
    try {
      await _rrepo!
          .updateApplicationStatus(c.applicationId ?? c.id, status: 'ÉLIGIBLE');
      if (mounted) {
        hrToast(context,
            'Candidat déclaré éligible ! La fiche personnel et un contrat '
            'brouillon ont été créés — préparez et signez le contrat avant de '
            'finaliser l\u2019embauche.');
      }
      _load();
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  /// Suppression d'un candidat (DELETE candidates/:id — miroir web L809-834).
  Future<void> _deleteCandidate(HrCandidateProfile c) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Supprimer ce candidat ?',
      message: 'Ce candidat, ses candidatures, entretiens et résultats de '
          'tests seront définitivement supprimés. Cette action est '
          'irréversible et ne peut pas être annulée.',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    try {
      await _rrepo!.deleteCandidate(c.id);
      if (mounted) hrToast(context, 'Candidat supprimé.');
      _load();
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  /// Évaluation recruteur (stars + avis) — miroir web L1944-1996 :
  /// PUT applications/:id/status {status, review: 'Évaluation: X/5. Note: …'}.
  Future<void> _rateCandidate(HrCandidateProfile c, int stars, String comment) async {
    try {
      await _rrepo!.updateApplicationStatus(
        c.applicationId ?? c.id,
        status: c.status,
        review: 'Évaluation: $stars/5. Note: $comment',
      );
      if (mounted) hrToast(context, 'Avis enregistré !');
      _load();
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  /// Réaffectation d'un staff embauché vers un nouveau poste
  /// (POST applications/:id/reassign — miroir web L2024-2051).
  Future<void> _reassignApplication(
    HrCandidateProfile c,
    HrCandidateApp app,
    String newJobId,
  ) async {
    try {
      final Map<String, dynamic>? res =
          await _rrepo!.reassignApplication(app.id, newJobId: newJobId);
      if (mounted) {
        hrToast(context,
            _asString(res?['message']) ??
                'Candidat réaffecté vers le nouveau poste.');
      }
      _load();
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  /// Téléchargement d'un document candidat → partage système
  /// (GET candidates/:id/documents/:docId/download ou filePath https).
  Future<void> _downloadDocument(HrCandidateProfile c, HrCandidateDoc doc) async {
    try {
      final String? filePath = doc.filePath;
      final Uint8List? bytes = (filePath != null && filePath.startsWith('http'))
          ? await _rrepo!.externalBytes(filePath)
          : await _rrepo!.documentBytes(c.id, doc.id);
      if (!mounted) return;
      if (bytes == null) {
        hrToast(context, 'Document introuvable ou vide.', error: true);
        return;
      }
      await ExportService.saveToDownloads(
        bytes: bytes,
        fileName: doc.fileName ?? 'document-candidat.pdf',
      );
      if (mounted) {
        hrToast(context, 'Document enregistré dans Téléchargements.');
      }
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  // ── Entretiens ──
  Future<void> _openInterviewSheet({HrInterview? interview}) async {
    final List<(String, String)> staffOptions = <(String, String)>[
      if (_recruiterName != null && _recruiterName!.isNotEmpty)
        (
          _recruiterName!,
          '$_recruiterName (Recruteur par défaut)',
        ),
      for (final HrStaff s in _staff)
        (
          '${s.firstName} ${s.lastName}'.trim(),
          '${s.firstName} ${s.lastName}'.trim() +
              ((s.position != null && s.position!.isNotEmpty)
                  ? ' (${s.position})'
                  : '')
        ),
    ];
    await hrShowSheet(
      context,
      builder: (_) => _InterviewFormSheet(
        candidates: _candidates,
        interview: interview,
        staffOptions: staffOptions,
        defaultFormat: _defaultInterviewFormat,
        defaultEvaluator: _recruiterName,
        defaultDelayHr: _defaultInterviewDelayHr,
        tenantAddress: _tenantAddress,
        onSubmit: (Map<String, dynamic> payload) async {
          if (interview == null) {
            await _rrepo!.createInterview(payload);
            if (mounted) {
              hrToast(context, 'Entretien programmé avec succès !');
            }
          } else {
            await _rrepo!.updateInterview(interview.id, payload);
            if (mounted) {
              hrToast(context, 'Entretien modifié avec succès !');
            }
          }
          if (mounted) Navigator.of(context).pop();
          _load();
        },
      ),
    );
  }

  Future<void> _deleteInterview(HrRecruitmentItem i) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Annuler cet entretien ?',
      message: 'L\'entretien ${i.staffName ?? i.title ?? ''} sera définitivement '
          'annulé et supprimé.',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    try {
      await _rrepo!.deleteInterview(i.id);
      if (mounted) hrToast(context, 'Entretien annulé.');
      _load();
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  /// Validation d'un entretien (PUT interviews/:id/validate — miroir web
  /// handleValidateInterview L953-975).
  Future<void> _openInterviewValidate(HrInterview i) async {
    await hrShowSheet(
      context,
      builder: (_) => _InterviewValidateSheet(
        interview: i,
        onSubmit: (String result, num score, String feedback) async {
          await _rrepo!.validateInterview(
            i.id,
            result: result,
            score: score,
            feedback: feedback.isEmpty ? null : feedback,
          );
          if (mounted) Navigator.of(context).pop();
          hrToast(
            context,
            result == 'RÉUSSI'
                ? 'Entretien validé ! Le candidat a été automatiquement '
                    'avancé à l\u2019étape Entretien.'
                : 'L\u2019entretien a été marqué comme échoué.',
          );
          _load();
        },
      ),
    );
  }

  // ── Tests / Questionnaires ──
  Future<void> _toggleQuestionnaire(HrQuestionnaire q, {bool force = false}) async {
    final bool expand = force || _expandedQuestionnaireId != q.id;
    setState(() => _expandedQuestionnaireId = expand ? q.id : null);
    if (!expand) return;
    final String? tenantId = hrTenantId(ref);
    if (tenantId == null || tenantId.isEmpty) return;
    final List<HrQuestionnaireResponse> rows =
        await _rrepo!.questionnaireResponses(tenantId, q.id);
    if (!mounted) return;
    setState(() => _questionnaireResponses = rows);
  }

  Future<void> _openQuestionnaireEditor({HrQuestionnaire? q}) async {
    await hrShowSheet(
      context,
      builder: (_) => _QuestionnaireEditorSheet(
        questionnaire: q,
        onSave: (Map<String, dynamic> payload) async {
          await _rrepo!.saveQuestionnaire(payload, id: q?.id);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Questionnaire sauvegardé !');
          _load();
        },
      ),
    );
  }

  Future<void> _publishQuestionnaire(HrQuestionnaire q) async {
    try {
      await _rrepo!.publishQuestionnaire(q.id);
      if (mounted) hrToast(context, 'Questionnaire publié !');
      _load();
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  Future<void> _deleteQuestionnaire(HrQuestionnaire q) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Supprimer ce questionnaire ?',
      message: 'Ce questionnaire et toutes ses réponses seront définitivement '
          'supprimés.',
      confirmLabel: 'Supprimer',
      danger: true,
    );
    if (!ok) return;
    try {
      await _rrepo!.deleteQuestionnaire(q.id);
      if (mounted) hrToast(context, 'Questionnaire supprimé.');
      _load();
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  /// Envoi du questionnaire à un candidat (POST :id/send — renvoie testUrl,
  /// miroir web handleSend L124-135).
  Future<void> _openSendQuestionnaire(HrQuestionnaire q) async {
    await hrShowSheet(
      context,
      builder: (_) => _SendQuestionnaireSheet(
        profiles: _profiles,
        onSend: (String candidateId) async {
          final Map<String, dynamic>? res =
              await _rrepo!.sendQuestionnaire(q.id, candidateId);
          if (mounted) Navigator.of(context).pop();
          hrToast(
            context,
            _asString(res?['testUrl']) != null
                ? 'Test envoyé ! Lien : ${_asString(res?['testUrl'])}'
                : 'Test envoyé au candidat !',
          );
        },
      ),
    );
  }

  /// Notation d'une réponse (GET test-responses/:id puis PUT :id/score,
  /// miroir web handleScore L137-149).
  Future<void> _openScoreResponse(
    HrQuestionnaire q,
    HrQuestionnaireResponse r,
  ) async {
    final String? tenantId = hrTenantId(ref);
    final Map<String, dynamic>? detail = tenantId == null || tenantId.isEmpty
        ? null
        : await _rrepo!.testResponseDetail(tenantId, r.id);
    if (!mounted) return;
    await hrShowSheet(
      context,
      builder: (_) => _ScoreResponseSheet(
        questionnaire: q,
        response: r,
        detail: detail ?? const <String, dynamic>{},
        onSubmit: (num score, String feedback) async {
          await _rrepo!.scoreTestResponse(
            r.id,
            recruiterScore: score,
            recruiterFeedback: feedback.isEmpty ? null : feedback,
          );
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Note enregistrée !');
          await _toggleQuestionnaire(q, force: true);
        },
      ),
    );
  }

  // ── Embauches ──
  /// « Préparer le contrat » — miroir web handlePrepareContract L1243-1254 :
  /// le contrat DRAFT est créé par le backend à la déclaration ÉLIGIBLE ;
  /// si absent (embauche directe sans staff), création via POST /hr/contracts.
  Future<void> _prepareContract(HrCandidateProfile c) async {
    final HrCandidateApp? app = c.primaryApp;
    if (app != null && (app.contractId ?? '').isNotEmpty) {
      hrToast(context,
          'Contrat déjà créé (${app.contractStatus == 'ACTIVE' ? 'actif' : 'brouillon'}) '
          '— préparez-le et signez-le dans l\u2019onglet Contrats du module RH.');
      return;
    }
    if (app == null || (app.staffId ?? '').isEmpty) {
      hrToast(context,
          'Contrat introuvable — aucun contrat n\u2019est associé à ce candidat. '
          'Veuillez rafraîchir la page et réessayer.',
          error: true);
      return;
    }
    await hrShowSheet(
      context,
      builder: (_) => _ContractCreateSheet(
        staffId: app.staffId!,
        candidateName: c.fullName,
        onSubmit: (Map<String, dynamic> payload) async {
          await _rrepo!.createContract(payload);
          if (mounted) Navigator.of(context).pop();
          hrToast(context,
              'Contrat brouillon créé — préparez-le et signez-le dans '
              'l\u2019onglet Contrats.');
          _load();
        },
      ),
    );
  }

  /// Embauche = PUT applications/:id/status {EMBAUCHÉ} (phase 2 du workflow,
  /// miroir web handleHireCandidate L1264-1299 — bloqué sans signature
  /// employeur du contrat).
  Future<void> _hireCandidate(HrCandidateProfile c) async {
    final HrCandidateApp? app = c.primaryApp;
    if (app == null || !app.isEmployerSigned) {
      hrToast(context,
          'Contrat non signé — veuillez préparer et signer le contrat d\u2019abord '
          'avant de finaliser l\u2019embauche.',
          error: true);
      return;
    }
    await hrShowSheet(
      context,
      builder: (_) => _HireConfirmSheet(
        profile: c,
        onSubmit: () async {
          await _rrepo!
              .updateApplicationStatus(c.applicationId ?? c.id, status: 'EMBAUCHÉ');
          if (mounted) Navigator.of(context).pop();
          hrToast(context,
              'Candidat embauché ! Un email avec le lien de signature du '
              'contrat a été envoyé au candidat. Ses identifiants de '
              'connexion seront créés automatiquement.');
          _load();
        },
      ),
    );
  }

  /// Renvoi de l'email de signature (POST contracts/:id/resend-sign-email,
  /// miroir web L2985-2999).
  Future<void> _resendSignEmail(HrCandidateProfile c) async {
    final String? contractId = c.primaryApp?.contractId;
    if (contractId == null || contractId.isEmpty) {
      hrToast(context, 'Aucun contrat rattaché à ce candidat.', error: true);
      return;
    }
    try {
      await _rrepo!.resendContractSignEmail(contractId);
      if (mounted) {
        hrToast(context,
            'Email renvoyé ! Le lien de signature a été renvoyé à ${c.fullName}.');
      }
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  // ── Base de talents ──
  Future<void> _openTalentAddSheet() async {
    await hrShowSheet(
      context,
      builder: (_) => _TalentAddSheet(
        profiles: _profiles,
        onSubmit: (String candidateId, String category, String status) async {
          await _rrepo!.addToTalentPool(candidateId,
              category: category, status: status);
          if (mounted) Navigator.of(context).pop();
          hrToast(context, 'Profil ajouté à la base de talents.');
          _load();
        },
      ),
    );
  }

  Future<void> _removeTalent(HrTalentPoolEntry t) async {
    final bool ok = await hrConfirm(
      context,
      title: 'Retirer de la base de talents ?',
      message: 'Ce profil sera retiré de la base de talents, mais le candidat '
          'ne sera pas supprimé.',
      confirmLabel: 'Retirer',
      danger: true,
    );
    if (!ok) return;
    try {
      await _rrepo!.removeFromTalentPool(t.id);
      if (mounted) hrToast(context, 'Profil retiré.');
      _load();
    } on ApiException catch (e) {
      _fail(e);
    } catch (e) {
      _fail(e);
    }
  }

  // ════════════════════════════════════════════════════════════════════════
  // BUILD
  // ════════════════════════════════════════════════════════════════════════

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
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: <Widget>[
          // ── Compteurs pipeline (cockpit conservé) ──
          Row(
            children: <Widget>[
              Expanded(
                child: HrStatCard(
                  label: 'Offres ouvertes',
                  value:
                      '${_jobs.where((HrRecruitmentItem j) => j.status.toUpperCase() == 'OPEN' || j.status.toUpperCase() == 'PUBLIÉE').length}',
                  icon: Icons.work_outline,
                  bg: const Color(0xFFEFF6FF),
                  fg: HelmPalette.navy700,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Candidats',
                  value: '${_profiles.isNotEmpty ? _profiles.length : _candidates.length}',
                  icon: Icons.person_search_outlined,
                  bg: const Color(0xFFFEF3C7),
                  fg: const Color(0xFFB45309),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Entretiens',
                  value: '${_interviewItems.isNotEmpty ? _interviewItems.length : _interviews.length}',
                  icon: Icons.forum_outlined,
                  bg: const Color(0xFFECFDF5),
                  fg: const Color(0xFF047857),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),

          // ── Cockpit HTIP (miroir web L1340-1346) ──
          Row(
            children: <Widget>[
              Expanded(
                child: HrStatCard(
                  label: 'Score moyen',
                  value: '$_avgFinalScore%',
                  sub: 'Score final composite',
                  icon: Icons.insights_outlined,
                  bg: const Color(0xFFFEF3C7),
                  fg: const Color(0xFFB45309),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Alertes risque',
                  value: '$_fraudAlerts',
                  sub: 'Détections HDIE',
                  icon: Icons.warning_amber_outlined,
                  bg: const Color(0xFFFFE4E6),
                  fg: const Color(0xFF9F1239),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: HrStatCard(
                  label: 'Recrutements',
                  value: '${_hiredCandidates.length}',
                  sub: 'Candidats embauchés',
                  icon: Icons.verified_outlined,
                  bg: const Color(0xFFDCFCE7),
                  fg: const Color(0xFF166534),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // ── Actions ──
          FadeSlideIn(
            child: Row(
              children: <Widget>[
                Expanded(
                  child: GradientButton(
                    label: 'Publier une offre',
                    icon: Icons.work_outline,
                    height: 44,
                    onPressed: () => _openJobSheet(),
                  ),
                ),
                const SizedBox(width: 8),
                _OutlinedAction(
                  label: 'Programmer un entretien',
                  icon: Icons.event_outlined,
                  onTap: () => _openInterviewSheet(),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ── Sous-onglets (miroir web) ──
          FadeSlideIn(
            child: _SubTabBar(
              tabs: _subTabs,
              activeId: _subTab,
              onSelect: (String id) => setState(() => _subTab = id),
            ),
          ),
          const SizedBox(height: 14),

          ...switch (_subTab) {
            'jobs' => _buildJobsSection(),
            'candidates' => _buildCandidatesSection(),
            'interviews' => _buildInterviewsSection(),
            'tests' => _buildTestsSection(),
            'embauches' => _buildEmbauchesSection(),
            'talent_pool' => _buildTalentSection(),
            _ => _buildJobsSection(),
          },
        ],
      ),
    );
  }

  // ─── Section OFFRES D'EMPLOI ────────────────────────────────────────────────

  List<Widget> _buildJobsSection() {
    return <Widget>[
      HrSectionHeader(
        title: 'Offres d\u2019emploi',
        trailing: Text(
          '${_jobOffers.isNotEmpty ? _jobOffers.length : _jobs.length} offre(s)',
          style: const TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            color: HelmPalette.graphite500,
          ),
        ),
      ),
      if (_jobOffers.isEmpty && _jobs.isEmpty)
        const HrEmptyState(
          message: 'Aucune offre d\u2019emploi enregistrée — publiez la première '
              'avec « Publier une offre ».',
          icon: Icons.work_off_outlined,
        )
      else if (_jobOffers.isNotEmpty)
        for (int i = 0; i < _jobOffers.length && i < 20; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: (i * 40) % 400),
            child: _JobTile(
              job: HrRecruitmentItem(
                id: _jobOffers[i].id,
                title: _jobOffers[i].title,
                position: _jobOffers[i].dept,
                status: _jobOffers[i].status,
                createdAt: _jobOffers[i].createdAt,
              ),
              offer: _jobOffers[i],
              onEdit: () => _openJobSheet(
                offer: _jobOffers[i],
                job: _jobs.any((HrRecruitmentItem j) => j.id == _jobOffers[i].id)
                    ? _jobs.firstWhere((HrRecruitmentItem j) => j.id == _jobOffers[i].id)
                    : null,
              ),
              onDeactivate: () => _jobLifecycle(
                HrRecruitmentItem(
                  id: _jobOffers[i].id,
                  title: _jobOffers[i].title,
                  status: _jobOffers[i].status,
                ),
                republish: false,
              ),
              onRepublish: () => _jobLifecycle(
                HrRecruitmentItem(
                  id: _jobOffers[i].id,
                  title: _jobOffers[i].title,
                  status: _jobOffers[i].status,
                ),
                republish: true,
              ),
              onDelete: () => _deleteJob(HrRecruitmentItem(
                id: _jobOffers[i].id,
                title: _jobOffers[i].title,
                status: _jobOffers[i].status,
              )),
              onShare: _jobOffers[i].status == 'PUBLIÉE'
                  ? () => _shareJob(_jobOffers[i])
                  : null,
            ),
          )
      else
        for (int i = 0; i < _jobs.length && i < 10; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: (i * 40) % 400),
            child: _JobTile(
              job: _jobs[i],
              offer: _offerById(_jobs[i].id),
              onEdit: () => _openJobSheet(job: _jobs[i]),
              onDeactivate: () => _jobLifecycle(_jobs[i], republish: false),
              onRepublish: () => _jobLifecycle(_jobs[i], republish: true),
              onDelete: () => _deleteJob(_jobs[i]),
              onShare: _offerById(_jobs[i].id) != null &&
                      _offerById(_jobs[i].id)!.status == 'PUBLIÉE'
                  ? () => _shareJob(_offerById(_jobs[i].id)!)
                  : null,
            ),
          ),
      const SizedBox(height: 14),
    ];
  }

  // ─── Section CANDIDATURES ───────────────────────────────────────────────────

  List<Widget> _buildCandidatesSection() {
    return <Widget>[
      HrSectionHeader(
        title: 'Candidatures reçues',
        trailing: _OutlinedAction(
          label: 'Enregistrer un candidat',
          icon: Icons.person_add_alt_1_outlined,
          onTap: _openCandidateCreateSheet,
        ),
      ),
      if (_profiles.isEmpty)
        const HrEmptyState(
          message:
              'Aucun candidat enregistré — les candidatures issues du portail '
              'carrière apparaissent ici, ou créez-en un manuellement.',
          icon: Icons.person_off_outlined,
        )
      else
        for (int i = 0; i < _profiles.length && i < 20; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: (i * 40) % 400),
            child: _CandidateTile(
              profile: _profiles[i],
              onDetails: () => _openCandidateSheet(_profiles[i]),
              onStatus: () => _openCandidateTransition(_profiles[i]),
              onDelete: () => _deleteCandidate(_profiles[i]),
            ),
          ),
      const SizedBox(height: 14),

      // ── Pipeline par candidature (vue héritée, 1 ligne = 1 candidature) ──
      HrSectionHeader(title: 'Pipeline des candidatures'),
      if (_applications.isEmpty)
        const HrEmptyState(
          message: 'Aucune candidature individuelle enregistrée.',
          icon: Icons.list_alt_outlined,
        )
      else
        for (int i = 0; i < _applications.length && i < 10; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: (i * 40) % 400),
            child: _ApplicationTile(
              app: _applications[i],
              onStatus: () => _openStatusSheet(_applications[i]),
            ),
          ),
      const SizedBox(height: 14),
    ];
  }

  // ─── Section ENTRETIENS ─────────────────────────────────────────────────────

  List<Widget> _buildInterviewsSection() {
    final List<HrInterview> filtered = _interviewItems
        .where((HrInterview i) =>
            _interviewFilter == 'TOUS' || i.status == _interviewFilter)
        .toList();
    return <Widget>[
      HrSectionHeader(
        title: 'Calendrier des entretiens',
        trailing: _OutlinedAction(
          label: 'Programmer un entretien',
          icon: Icons.event_outlined,
          onTap: () => _openInterviewSheet(),
        ),
      ),
      HrFilterRow(
        label: 'Filtre',
        options: const <(String, String)>[
          ('TOUS', 'Tous'),
          ('PLANIFIÉ', 'Planifiés'),
          ('EN_COURS', 'En cours'),
          ('TERMINÉ', 'Terminés'),
        ],
        selectedId: _interviewFilter,
        onSelect: (String id) => setState(() => _interviewFilter = id),
      ),
      const SizedBox(height: 10),
      if (_interviewItems.isEmpty && _interviews.isEmpty)
        HrEmptyState(
          message: _interviewFilter == 'PLANIFIÉ'
              ? 'Aucun entretien planifié.'
              : _interviewFilter == 'EN_COURS'
                  ? 'Aucun entretien en cours.'
                  : _interviewFilter == 'TERMINÉ'
                      ? 'Aucun entretien terminé.'
                      : 'Aucun entretien programmé — programmez-en un avec '
                          '« Programmer un entretien ».',
          icon: Icons.event_busy_outlined,
        )
      else if (_interviewItems.isNotEmpty)
        for (int i = 0; i < filtered.length && i < 20; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: (i * 40) % 400),
            child: _InterviewTile(
              i: _legacyInterviewItem(filtered[i]),
              interview: filtered[i],
              onValidate: filtered[i].status != 'TERMINÉ'
                  ? () => _openInterviewValidate(filtered[i])
                  : null,
              onEdit: () => _openInterviewSheet(interview: filtered[i]),
              onDelete: () => _deleteInterview(_legacyInterviewItem(filtered[i])),
            ),
          )
      else
        for (int i = 0; i < _interviews.length && i < 10; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: (i * 40) % 400),
            child: _InterviewTile(
              i: _interviews[i],
              onDelete: () => _deleteInterview(_interviews[i]),
            ),
          ),
      const SizedBox(height: 14),
    ];
  }

  // ─── Section TESTS (miroir TestQuestionnaireManager) ────────────────────────

  List<Widget> _buildTestsSection() {
    return <Widget>[
      HrSectionHeader(
        title: 'Tests d\u2019évaluation & Questionnaires',
        trailing: _OutlinedAction(
          label: 'Créer un questionnaire',
          icon: Icons.add_outlined,
          onTap: () => _openQuestionnaireEditor(),
        ),
      ),
      if (_questionnaires.isEmpty)
        const HrEmptyState(
          message: 'Aucun questionnaire créé. Cliquez sur « Créer un '
              'questionnaire » pour commencer.',
          icon: Icons.fact_check_outlined,
        )
      else
        for (int i = 0; i < _questionnaires.length && i < 20; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: (i * 40) % 400),
            child: _QuestionnaireTile(
              questionnaire: _questionnaires[i],
              expanded: _expandedQuestionnaireId == _questionnaires[i].id,
              responses: _expandedQuestionnaireId == _questionnaires[i].id
                  ? _questionnaireResponses
                  : const <HrQuestionnaireResponse>[],
              onToggle: () => _toggleQuestionnaire(_questionnaires[i]),
              onEdit: () => _openQuestionnaireEditor(q: _questionnaires[i]),
              onPublish: () => _publishQuestionnaire(_questionnaires[i]),
              onDelete: () => _deleteQuestionnaire(_questionnaires[i]),
              onSend: () => _openSendQuestionnaire(_questionnaires[i]),
              onScore: (HrQuestionnaireResponse r) =>
                  _openScoreResponse(_questionnaires[i], r),
            ),
          ),
      const SizedBox(height: 14),
    ];
  }

  // ─── Section EMBAUCHES (miroir web L2648-3118) ──────────────────────────────

  List<Widget> _buildEmbauchesSection() {
    return <Widget>[
      HrSectionHeader(title: 'Embauches et Contrats'),
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(
          'Workflow en deux étapes : 1) Déclarer éligible (crée la fiche '
          'personnel + contrat brouillon), 2) préparer & signer le contrat, '
          'puis 3) embaucher (envoie l\u2019email au candidat).',
          style: const TextStyle(
            fontSize: 11,
            color: HelmPalette.graphite500,
            height: 1.45,
          ),
        ),
      ),

      // ── Éligibles en préparation ──
      if (_eligibleCandidates.isNotEmpty) ...<Widget>[
        _EmbaucheSectionBadge(
          label:
              '${_eligibleCandidates.length} éligible${_eligibleCandidates.length != 1 ? 's' : ''} en préparation',
          bg: const Color(0xFFEDE9FE),
          fg: const Color(0xFF6D28D9),
          hint: 'Contrat à préparer et signer par le recruteur avant l\u2019embauche',
        ),
        for (int i = 0; i < _eligibleCandidates.length && i < 20; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: (i * 40) % 400),
            child: _EligibleTile(
              profile: _eligibleCandidates[i],
              onPrepare: () => _prepareContract(_eligibleCandidates[i]),
              onHire: () => _hireCandidate(_eligibleCandidates[i]),
            ),
          ),
        const SizedBox(height: 14),
      ],

      // ── Prêts à déclarer éligibles (score ≥ 50) ──
      _EmbaucheSectionBadge(
        label:
            '${_readyForHire.length} candidat${_readyForHire.length != 1 ? 's' : ''} à déclarer éligible${_readyForHire.length != 1 ? 's' : ''}',
        bg: const Color(0xFFDBEAFE),
        fg: HelmPalette.navy800,
        hint: 'Prêts à déclarer éligibles (score final ≥ $_minHireScore%)',
      ),
      if (_readyForHire.isEmpty)
        const HrEmptyState(
          message: 'Aucun candidat à déclarer éligible pour le moment. Les '
              'candidats doivent avoir un score final ≥ 50% et avoir passé '
              'les étapes Entretien ou Test.',
          icon: Icons.badge_outlined,
        )
      else
        for (int i = 0; i < _readyForHire.length && i < 20; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: (i * 40) % 400),
            child: _ReadyTile(
              profile: _readyForHire[i],
              force: false,
              onDeclare: () => _declareEligible(_readyForHire[i]),
            ),
          ),
      const SizedBox(height: 14),

      // ── Score insuffisant (déclaration non recommandée — miroir web L2872) ──
      if (_notRecommendedForHire.isNotEmpty) ...<Widget>[
        _EmbaucheSectionBadge(
          label: '${_notRecommendedForHire.length} score insuffisant',
          bg: const Color(0xFFFEF3C7),
          fg: const Color(0xFFB45309),
          hint: 'Score final < $_minHireScore% — déclaration d\u2019éligibilité '
              'non recommandée',
        ),
        for (int i = 0; i < _notRecommendedForHire.length && i < 20; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: (i * 40) % 400),
            child: _ReadyTile(
              profile: _notRecommendedForHire[i],
              force: true,
              onDeclare: () => _declareEligible(_notRecommendedForHire[i]),
            ),
          ),
        const SizedBox(height: 14),
      ],

      // ── Embauchés ──
      _EmbaucheSectionBadge(
        label: '${_hiredCandidates.length} embauché${_hiredCandidates.length != 1 ? 's' : ''}',
        bg: const Color(0xFFDCFCE7),
        fg: const Color(0xFF166534),
        hint: 'Candidats déjà recrutés',
      ),
      if (_hiredCandidates.isEmpty)
        const HrEmptyState(
          message: 'Aucun recrutement validé pour le moment.',
          icon: Icons.badge_outlined,
        )
      else
        for (int i = 0; i < _hiredCandidates.length && i < 20; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: (i * 40) % 400),
            child: _HiredTile(
              profile: _hiredCandidates[i],
              onResend: () => _resendSignEmail(_hiredCandidates[i]),
            ),
          ),
      const SizedBox(height: 14),
    ];
  }

  // ─── Section BASE DE TALENTS ────────────────────────────────────────────────

  List<Widget> _buildTalentSection() {
    return <Widget>[
      HrSectionHeader(
        title: 'Base de talents',
        trailing: _OutlinedAction(
          label: 'Ajouter à la base',
          icon: Icons.star_border,
          onTap: _openTalentAddSheet,
        ),
      ),
      if (_talents.isEmpty)
        const HrEmptyState(
          message: 'Aucun profil enregistré dans la base de talents — conservez '
              'ici les candidats prometteurs pour de futures offres.',
          icon: Icons.star_border,
        )
      else
        for (int i = 0; i < _talents.length && i < 20; i++)
          FadeSlideIn(
            delay: Duration(milliseconds: (i * 40) % 400),
            child: _TalentTile(
              entry: _talents[i],
              onRemove: () => _removeTalent(_talents[i]),
            ),
          ),
      const SizedBox(height: 14),
    ];
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Barre de sous-onglets (miroir web L1362-1386 : chip actif bleu marine plein).
// ─────────────────────────────────────────────────────────────────────────────
class _SubTabBar extends StatelessWidget {
  const _SubTabBar({required this.tabs, required this.activeId, required this.onSelect});

  final List<(String, String, IconData)> tabs;
  final String activeId;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: tabs.length,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (BuildContext context, int index) {
          final (String id, String label, IconData icon) = tabs[index];
          final bool active = id == activeId;
          return Material(
            color: active ? HelmPalette.navySite : Colors.white,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              onTap: () => onSelect(id),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: active
                        ? HelmPalette.navySite
                        : HelmPalette.borderLight,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(icon,
                        size: 15,
                        color: active ? Colors.white : HelmPalette.graphite500),
                    const SizedBox(width: 6),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: active ? Colors.white : HelmPalette.graphite700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Pastille score global (miroir web L1742 : navy si ≥ seuil, rouge sinon).
// ─────────────────────────────────────────────────────────────────────────────
class _ScoreChip extends StatelessWidget {
  const _ScoreChip({required this.score, this.threshold = 50});

  final num score;
  final int threshold;

  @override
  Widget build(BuildContext context) {
    final bool ok = score >= threshold;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: ok ? const Color(0xFFEEF2FF) : const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: ok
              ? HelmPalette.navy700.withValues(alpha: 0.25)
              : HelmPalette.crimson600.withValues(alpha: 0.25),
        ),
      ),
      child: Text(
        '$score%',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          color: ok ? HelmPalette.navy700 : HelmPalette.crimson600,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Pastille risques HDIE (miroir web L1745 : emerald si « Aucun », amber sinon).
// ─────────────────────────────────────────────────────────────────────────────
class _RiskChip extends StatelessWidget {
  const _RiskChip({this.risks});

  final String? risks;

  @override
  Widget build(BuildContext context) {
    final String value = (risks == null || risks!.isEmpty) ? 'Aucun' : risks!;
    final bool ok = value == 'Aucun';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: ok ? const Color(0xFFECFDF5) : const Color(0xFFFEF3C7),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            ok ? Icons.check_circle_outline : Icons.warning_amber_outlined,
            size: 11,
            color: ok ? const Color(0xFF16A34A) : const Color(0xFFB45309),
          ),
          const SizedBox(width: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              color: ok ? const Color(0xFF16A34A) : const Color(0xFFB45309),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Badge de compte de section Embauches (miroir des puces web L2662, L2792…).
// ─────────────────────────────────────────────────────────────────────────────
class _EmbaucheSectionBadge extends StatelessWidget {
  const _EmbaucheSectionBadge({
    required this.label,
    required this.bg,
    required this.fg,
    this.hint,
  });

  final String label;
  final Color bg;
  final Color fg;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              label.toUpperCase(),
              style: TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w900,
                color: fg,
                letterSpacing: 0.6,
              ),
            ),
          ),
          if (hint != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              hint!,
              style: const TextStyle(
                fontSize: 10.5,
                color: HelmPalette.graphite500,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Chip désactivé (bouton « Embaucher » bloqué sans signature — web L2763-2769).
// ─────────────────────────────────────────────────────────────────────────────
class _DisabledChip extends StatelessWidget {
  const _DisabledChip({required this.label, required this.icon, this.hint});

  final String label;
  final IconData icon;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: hint ?? label,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(HelmRadius.chip),
          border: Border.all(color: HelmPalette.borderLight),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 13.5, color: HelmPalette.graphite500),
            const SizedBox(width: 5),
            Text(
              label,
              style: const TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                color: HelmPalette.graphite500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Bouton contour (actions secondaires).
// ─────────────────────────────────────────────────────────────────────────────
class _OutlinedAction extends StatelessWidget {
  const _OutlinedAction({required this.label, required this.icon, required this.onTap});

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.navySite.withValues(alpha: 0.35)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 16, color: HelmPalette.navySite),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navySite,
                  ),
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
// Tuile offre d'emploi (publiée / clôturée / supprimée / éditée / partagée).
// ─────────────────────────────────────────────────────────────────────────────
class _JobTile extends StatelessWidget {
  const _JobTile({
    required this.job,
    required this.onEdit,
    required this.onDeactivate,
    required this.onRepublish,
    required this.onDelete,
    this.offer,
    this.onShare,
  });

  final HrRecruitmentItem job;
  final HrJobOffer? offer;
  final VoidCallback onEdit;
  final VoidCallback onDeactivate;
  final VoidCallback onRepublish;
  final VoidCallback onDelete;
  final VoidCallback? onShare;

  bool get _isOpen {
    final String s = job.status.toUpperCase();
    return s == 'OPEN' || s == 'PUBLIÉE' || s == 'BROUILLON';
  }

  @override
  Widget build(BuildContext context) {
    final HrJobOffer? o = offer;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: o != null && o.status == 'DÉSACTIVÉE'
              ? const Color(0xFFFDE68A)
              : HelmPalette.borderLight,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.work_outline,
                size: 15, color: HelmPalette.navy700),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  job.title ?? o?.title ?? 'Offre d\u2019emploi',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                if (o?.ref != null)
                  Text(
                    'Réf. ${o!.ref} · ${o.candidatesCount} candidat${o.candidatesCount != 1 ? 's' : ''}',
                    style: const TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.navy700,
                    ),
                  ),
                if (job.position != null)
                  Text(
                    job.position!,
                    style: const TextStyle(
                        fontSize: 9.5, color: HelmPalette.graphite500),
                  ),
                if (o != null) ...<Widget>[
                  const SizedBox(height: 5),
                  Wrap(
                    spacing: 10,
                    runSpacing: 3,
                    children: <Widget>[
                      if ((o.loc ?? o.dept) != null)
                        _JobMetaIcon(
                          icon: Icons.location_on_outlined,
                          text: '${o.loc ?? o.dept} · ${o.contractType ?? 'CDI'}',
                        ),
                      if (o.salary != null)
                        _JobMetaIcon(icon: Icons.payments_outlined, text: o.salary!),
                      if (o.academicLevel != null)
                        _JobMetaIcon(
                            icon: Icons.school_outlined, text: o.academicLevel!),
                    ],
                  ),
                ],
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    HrActionChip(
                        label: 'Modifier',
                        icon: Icons.edit_outlined,
                        onTap: onEdit),
                    if (_isOpen)
                      HrActionChip(
                          label: 'Clôturer',
                          icon: Icons.lock_outline,
                          danger: true,
                          onTap: onDeactivate)
                    else
                      HrActionChip(
                          label: 'Republier',
                          icon: Icons.campaign_outlined,
                          onTap: onRepublish),
                    if (onShare != null)
                      HrActionChip(
                          label: 'Partager',
                          icon: Icons.share_outlined,
                          onTap: onShare!),
                    HrActionChip(
                        label: 'Supprimer',
                        icon: Icons.delete_outline,
                        danger: true,
                        onTap: onDelete),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          hrBadge(kJobOfferStatusBadges, job.status.toUpperCase()),
        ],
      ),
    );
  }
}

/// Métadonnée d'offre (icône + texte compact).
class _JobMetaIcon extends StatelessWidget {
  const _JobMetaIcon({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(icon, size: 11.5, color: HelmPalette.graphite500),
        const SizedBox(width: 3),
        Flexible(
          child: Text(
            text,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 9.5, color: HelmPalette.graphite500),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille de partage de l'offre (miroir web L1475-1501 : Facebook, X,
// LinkedIn, WhatsApp, copier le lien — via share_plus).
// ─────────────────────────────────────────────────────────────────────────────
class _JobShareSheet extends StatelessWidget {
  const _JobShareSheet({required this.offer});

  final HrJobOffer offer;

  String get _shareUrl =>
      '${ApiConstants.webAppBase}/jobs/${offer.slug ?? offer.id}';

  String get _shareText =>
      'Opportunité : ${offer.title ?? 'Offre d\u2019emploi'} — '
      '${offer.loc ?? 'Bénin'}'
      '${offer.contractType != null ? ' (${offer.contractType})' : ''}. '
      'Postulez maintenant sur Academia Helm !';

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(ClipboardData(text: _shareUrl));
    if (context.mounted) hrToast(context, 'Lien copié !');
  }

  @override
  Widget build(BuildContext context) {
    final String url = Uri.encodeComponent(_shareUrl);
    final String text = Uri.encodeComponent(_shareText);
    return HrSheetShell(
      title: 'Partager l\u2019offre',
      subtitle: offer.title,
      submitLabel: 'Partager (toutes les apps)',
      submitIcon: Icons.share_outlined,
      onSubmit: () async {
        await Share.share('$_shareText\n$_shareUrl',
            subject: offer.title ?? 'Offre d\u2019emploi');
      },
      children: <Widget>[
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Text(
            _shareUrl,
            style: const TextStyle(
              fontSize: 10.5,
              color: HelmPalette.navy700,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 4),
        _ShareRow(
          label: 'Facebook',
          icon: Icons.facebook_outlined,
          color: const Color(0xFF1877F2),
          onTap: () => Share.shareUri(Uri.parse(
              'https://www.facebook.com/sharer/sharer.php?u=$url&quote=$text')),
        ),
        _ShareRow(
          label: 'X (Twitter)',
          icon: Icons.alternate_email_outlined,
          color: const Color(0xFF000000),
          onTap: () => Share.shareUri(Uri.parse(
              'https://twitter.com/intent/tweet?text=$text&url=$url')),
        ),
        _ShareRow(
          label: 'LinkedIn',
          icon: Icons.business_center_outlined,
          color: const Color(0xFF0A66C2),
          onTap: () => Share.shareUri(Uri.parse(
              'https://www.linkedin.com/sharing/share-offsite/?url=$url')),
        ),
        _ShareRow(
          label: 'WhatsApp',
          icon: Icons.chat_outlined,
          color: const Color(0xFF25D366),
          onTap: () => Share.shareUri(
              Uri.parse('https://wa.me/?text=$text%20$url')),
        ),
        _ShareRow(
          label: 'Copier le lien',
          icon: Icons.link_outlined,
          color: HelmPalette.graphite700,
          onTap: () => _copy(context),
        ),
      ],
    );
  }
}

/// Rangée de cible de partage.
class _ShareRow extends StatelessWidget {
  const _ShareRow({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Row(
              children: <Widget>[
                Icon(icon, size: 17, color: color),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite900,
                    ),
                  ),
                ),
                const Icon(Icons.chevron_right,
                    size: 16, color: HelmPalette.graphite500),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile candidature — statut pipeline changeable (PUT applications/:id/status).
// ─────────────────────────────────────────────────────────────────────────────
class _ApplicationTile extends StatelessWidget {
  const _ApplicationTile({required this.app, required this.onStatus});

  final HrApplicationItem app;
  final VoidCallback onStatus;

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
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: const BoxDecoration(
              color: Color(0xFFFEF3C7),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.person_outline,
                size: 15, color: Color(0xFFB45309)),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  app.candidateName ?? 'Candidat',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                if (app.jobTitle != null)
                  Text(
                    'Poste visé : ${app.jobTitle}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 9.5, color: HelmPalette.graphite500),
                  ),
                if (app.review != null && app.review!.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      app.review!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 9.5,
                        fontStyle: FontStyle.italic,
                        color: HelmPalette.graphite500,
                      ),
                    ),
                  ),
                const SizedBox(height: 6),
                HrActionChip(
                    label: 'Changer le statut',
                    icon: Icons.tune_outlined,
                    onTap: onStatus),
              ],
            ),
          ),
          const SizedBox(width: 6),
          hrBadge(kApplicationStatusBadges, app.status.toUpperCase()),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile candidat structurée (miroir de la table web L1725-1795 : Candidat |
// Poste ciblé | Score global | Risques | Statut | Actions).
// ─────────────────────────────────────────────────────────────────────────────
class _CandidateTile extends StatelessWidget {
  const _CandidateTile({
    required this.profile,
    required this.onDetails,
    required this.onStatus,
    required this.onDelete,
  });

  final HrCandidateProfile profile;
  final VoidCallback onDetails;
  final VoidCallback onStatus;
  final VoidCallback onDelete;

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
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: const BoxDecoration(
              color: Color(0xFFFEF3C7),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.person_outline,
                size: 15, color: Color(0xFFB45309)),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  profile.fullName.isEmpty
                      ? 'Candidat'
                      : profile.fullName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  'Poste ciblé : ${profile.jobTitle ?? 'Aucun poste'}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    _ScoreChip(score: profile.finalScore),
                    _RiskChip(risks: profile.risks),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    HrActionChip(
                        label: 'Détails fiche',
                        icon: Icons.description_outlined,
                        onTap: onDetails),
                    HrActionChip(
                        label: 'Changer le statut',
                        icon: Icons.tune_outlined,
                        onTap: onStatus),
                    HrActionChip(
                        label: 'Supprimer',
                        icon: Icons.delete_outline,
                        danger: true,
                        onTap: onDelete),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          hrBadge(kApplicationStatusBadges, profile.status.toUpperCase()),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile entretien (validation / modification / annulation).
// ─────────────────────────────────────────────────────────────────────────────
class _InterviewTile extends StatelessWidget {
  const _InterviewTile({
    required this.i,
    required this.onDelete,
    this.interview,
    this.onValidate,
    this.onEdit,
  });

  final HrRecruitmentItem i;
  final HrInterview? interview;
  final VoidCallback? onValidate;
  final VoidCallback? onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final HrInterview? it = interview;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: const Color(0xFFECFDF5),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.forum_outlined,
                size: 15, color: Color(0xFF047857)),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  i.staffName ?? i.title ?? 'Entretien',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                if (it != null)
                  Wrap(
                    spacing: 10,
                    runSpacing: 3,
                    children: <Widget>[
                      _JobMetaIcon(
                          icon: Icons.schedule_outlined,
                          text: '${it.date ?? '—'} à ${it.time ?? '—'}'),
                      _JobMetaIcon(
                          icon: Icons.location_on_outlined,
                          text: 'Format : ${it.format ?? '—'}'),
                      _JobMetaIcon(
                          icon: Icons.people_outline,
                          text: 'Évaluateur : ${it.evaluator ?? '—'}'),
                    ],
                  ),
                if (it != null && (it.feedback ?? '').isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'Retour : ${it.feedback}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 9.5,
                        color: Color(0xFF1D4ED8),
                      ),
                    ),
                  ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    if (onValidate != null)
                      HrActionChip(
                          label: 'Valider',
                          icon: Icons.check_circle_outline,
                          onTap: onValidate!),
                    if (onEdit != null)
                      HrActionChip(
                          label: 'Modifier',
                          icon: Icons.edit_outlined,
                          onTap: onEdit!),
                    HrActionChip(
                        label: 'Annuler',
                        icon: Icons.delete_outline,
                        danger: true,
                        onTap: onDelete),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          if (it != null)
            _interviewStateBadge(it)
          else
            hrBadge(kRecruitmentStatusBadges, i.status.toUpperCase()),
        ],
      ),
    );
  }
}

/// Badge d'état d'entretien (statut + résultat — miroir web L2321-2335).
Widget _interviewStateBadge(HrInterview i) {
  final String status = i.status.toUpperCase();
  String key = 'PLANIFIÉ';
  if (status == 'EN_COURS') {
    key = 'EN_COURS';
  } else if (status == 'TERMINÉ') {
    final String result = (i.result ?? '').toUpperCase();
    if (result == 'RÉUSSI') {
      key = 'TERMINÉ_RÉUSSI';
    } else if (result == 'ÉCHOUÉ') {
      key = 'TERMINÉ_ÉCHOUÉ';
    } else {
      key = 'TERMINÉ';
    }
  }
  return hrBadge(kInterviewStateBadges, key);
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « offre d'emploi » — formulaire complet (miroir du modal web
// L1518-1699 : intitulé, département, localisation, statut contractuel,
// type de contrat, salaire, statut d'offre, niveau académique, expérience,
// description, missions, responsabilités, compétences, atouts).
// ─────────────────────────────────────────────────────────────────────────────
class _JobFormSheet extends StatefulWidget {
  const _JobFormSheet({
    required this.onSubmit,
    this.job,
    this.offer,
    this.departments = const <String>[],
    this.tenantAddress = '',
  });

  final HrRecruitmentItem? job;
  final HrJobOffer? offer;
  final List<String> departments;
  final String tenantAddress;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_JobFormSheet> createState() => _JobFormSheetState();
}

class _JobFormSheetState extends State<_JobFormSheet> {
  late final HrJobOffer? _offer = widget.offer;
  late final bool _isEdit = widget.job != null || widget.offer != null;

  late final TextEditingController _title = TextEditingController(
      text: _offer?.title ?? widget.job?.title ?? '');
  late final TextEditingController _departmentText = TextEditingController(
      text: _offer?.dept ?? widget.job?.position ?? '');
  late final TextEditingController _location = TextEditingController(
      text: _offer?.loc ?? '');
  late final TextEditingController _salary =
      TextEditingController(text: _offer?.salary ?? '');
  late final TextEditingController _academicLevel =
      TextEditingController(text: _offer?.academicLevel ?? '');
  late final TextEditingController _experience =
      TextEditingController(text: _offer?.experience ?? '');
  late final TextEditingController _description = TextEditingController(
      text: _offer?.description ?? '');
  late final TextEditingController _missions =
      TextEditingController(text: _offer?.missions ?? '');
  late final TextEditingController _responsibilities =
      TextEditingController(text: _offer?.responsibilities ?? '');
  late final TextEditingController _skills =
      TextEditingController(text: _offer?.skillsRequired ?? '');
  late final TextEditingController _assets =
      TextEditingController(text: _offer?.assets ?? '');
  late String _department = _offer?.dept ?? widget.job?.position ?? '';
  late String _statutContractuel = _offer?.statutContractuel ?? 'SALARIE_DECLARE';
  late String _contractType =
      _offer?.contractType ?? (_statutContractuel == 'PRESTATAIRE_SERVICE' ? 'PRESTATION' : 'CDI');
  late String _offerStatus = _offer?.status ?? 'PUBLIÉE';
  bool _loading = false;
  String? _error;

  static const List<(String, String)> _offerStatuses = <(String, String)>[
    ('BROUILLON', 'Brouillon'),
    ('PUBLIÉE', 'Publiée'),
    ('DÉSACTIVÉE', 'Désactivée'),
    ('FERMÉE', 'Fermée'),
    ('ARCHIVÉE', 'Archivée'),
  ];

  Future<void> _submit() async {
    if (_title.text.trim().isEmpty) {
      setState(() => _error = 'L\u2019intitulé du poste est obligatoire.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final String dept = _departmentValue;
    final Map<String, dynamic> payload = <String, dynamic>{
      'title': _title.text.trim(),
      if (dept.isNotEmpty) 'department': dept,
      if (_location.text.trim().isNotEmpty) 'location': _location.text.trim(),
      'statutContractuel': _statutContractuel,
      // Un prestataire signe un contrat de PRESTATION (pas un CDI/CDD — web L1578).
      'contractType': _statutContractuel == 'PRESTATAIRE_SERVICE'
          ? 'PRESTATION'
          : _contractType,
      if (_salary.text.trim().isNotEmpty) 'salary': _salary.text.trim(),
      if (_isEdit) 'status': _offerStatus,
      if (_academicLevel.text.trim().isNotEmpty)
        'academicLevel': _academicLevel.text.trim(),
      if (_experience.text.trim().isNotEmpty)
        'experience': _experience.text.trim(),
      if (_description.text.trim().isNotEmpty)
        'description': _description.text.trim(),
      if (_missions.text.trim().isNotEmpty) 'missions': _missions.text.trim(),
      if (_responsibilities.text.trim().isNotEmpty)
        'responsibilities': _responsibilities.text.trim(),
      if (_skills.text.trim().isNotEmpty) 'skillsRequired': _skills.text.trim(),
      if (_assets.text.trim().isNotEmpty) 'assets': _assets.text.trim(),
      // À la création, l'offre est publiée par défaut (miroir web L264).
      if (!_isEdit) 'status': 'PUBLIÉE',
    };
    try {
      await widget.onSubmit(payload);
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
          _error = 'Erreur lors de l\u2019enregistrement de l\u2019offre.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool prestataire = _statutContractuel == 'PRESTATAIRE_SERVICE';
    return HrSheetShell(
      title: _isEdit
          ? 'Modifier l\u2019offre d\u2019emploi'
          : 'Créer une offre d\u2019emploi détaillée',
      subtitle: 'L\u2019offre est visible sur le portail carrière publique',
      submitLabel: _isEdit ? 'Enregistrer les modifications' : 'Enregistrer l\u2019offre',
      submitIcon: Icons.campaign_outlined,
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
        HrField(
            label: 'Intitulé du poste',
            controller: _title,
            hint: 'Ex. : Enseignant des matières scientifiques'),
        if (widget.departments.isNotEmpty) ...<Widget>[
          HrSelectField(
            label: 'Département',
            value: _department,
            options: <(String, String)>[
              for (final String d in widget.departments) (d, d),
              ('__custom__', 'Autre (saisie libre)'),
            ],
            onChanged: (String? v) => setState(() => _department = v ?? ''),
          ),
          if (_department == '__custom__')
            HrField(
              label: 'Département (libre)',
              controller: _departmentText,
              hint: 'Ex. : Secondaire',
            ),
        ] else
          HrField(
              label: 'Département',
              controller: _departmentText,
              hint: 'Ex. : Secondaire'),
        HrField(
          label: 'Localisation',
          controller: _location,
          hint: widget.tenantAddress.isEmpty
              ? 'Adresse de l\u2019école'
              : widget.tenantAddress,
        ),
        HrSelectField(
          label: 'Statut contractuel',
          value: _statutContractuel,
          options: const <(String, String)>[
            ('SALARIE_DECLARE', 'Salarié déclaré (CNSS)'),
            ('SALARIE_NON_DECLARE', 'Salarié non déclaré'),
            ('PRESTATAIRE_SERVICE', 'Prestataire de services'),
          ],
          onChanged: (String? v) {
            final String statut = v ?? 'SALARIE_DECLARE';
            setState(() {
              _statutContractuel = statut;
              // Un prestataire signe un contrat de PRESTATION (miroir web L1578).
              _contractType = statut == 'PRESTATAIRE_SERVICE'
                  ? 'PRESTATION'
                  : (_contractType == 'PRESTATION' ? 'CDI' : _contractType);
            });
          },
        ),
        HrSelectField(
          label: 'Type de contrat',
          value: prestataire ? 'PRESTATION' : _contractType,
          options: prestataire
              ? const <(String, String)>[('PRESTATION', 'Prestation de services')]
              : const <(String, String)>[
                  ('CDI', 'CDI'),
                  ('CDD', 'CDD'),
                ],
          // Bloqué en mode prestataire (miroir du select désactivé web L1593).
          onChanged: prestataire
              ? (_) {}
              : (String? v) => setState(() => _contractType = v ?? 'CDI'),
        ),
        if (prestataire)
          const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: Text(
              'Type imposé par le statut prestataire — pas de CDI/CDD.',
              style: TextStyle(fontSize: 9.5, color: HelmPalette.graphite500),
            ),
          ),
        HrField(
            label: 'Salaire / Échelle',
            controller: _salary,
            hint: 'Ex : 400k - 500k XOF'),
        if (_isEdit)
          HrSelectField(
            label: 'Statut de l\u2019offre',
            value: _offerStatus,
            options: _offerStatuses,
            onChanged: (String? v) =>
                setState(() => _offerStatus = v ?? 'PUBLIÉE'),
          ),
        HrField(
            label: 'Niveau académique requis',
            controller: _academicLevel,
            hint: 'Ex : Master'),
        HrField(
            label: 'Expérience exigée',
            controller: _experience,
            hint: 'Ex : 3 ans'),
        HrField(
          label: 'Description générale',
          controller: _description,
          maxLines: 4,
          hint: 'Présentez le poste, le contexte, les enjeux…',
        ),
        HrField(
          label: 'Missions clés',
          controller: _missions,
          maxLines: 4,
          hint: 'Listez les missions principales.',
        ),
        HrField(
          label: 'Responsabilités',
          controller: _responsibilities,
          maxLines: 4,
          hint: 'Décrivez les responsabilités du poste.',
        ),
        HrField(
          label: 'Compétences recherchées',
          controller: _skills,
          maxLines: 3,
          hint: 'Listez les compétences recherchées.',
        ),
        HrField(
          label: 'Atouts (bonus)',
          controller: _assets,
          maxLines: 3,
          hint: 'Listez les atouts souhaités.',
        ),
      ],
    );
  }

  /// Valeur effective du département : saisie libre, sélection personnalisée
  /// ou département choisi dans le catalogue.
  String get _departmentValue {
    if (widget.departments.isEmpty) return _departmentText.text.trim();
    if (_department == '__custom__') return _departmentText.text.trim();
    return _department.trim();
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « statut de candidature » (UpdateApplicationStatusDto). La liste
// peut être restreinte aux transitions valides (miroir VALID_TRANSITIONS web).
// ─────────────────────────────────────────────────────────────────────────────
class _ApplicationStatusSheet extends StatefulWidget {
  const _ApplicationStatusSheet({
    required this.application,
    required this.onSubmit,
    this.allowed,
  });

  final HrApplicationItem application;
  final Future<void> Function(String status, String? review) onSubmit;

  /// Options restreintes [(value, label)] — sinon liste complète.
  final List<(String, String)>? allowed;

  @override
  State<_ApplicationStatusSheet> createState() => _ApplicationStatusSheetState();
}

class _ApplicationStatusSheetState extends State<_ApplicationStatusSheet> {
  late String _status = widget.application.status;
  final TextEditingController _review = TextEditingController();
  bool _loading = false;
  String? _error;

  late final List<(String, String)> _statuses = widget.allowed ??
      const <(String, String)>[
        ('NOUVEAU', 'Nouveau'),
        ('EN_COURS', 'En cours d\u2019examen'),
        ('ENTRETIEN', 'Entretien'),
        ('TEST', 'Test'),
        ('ÉLIGIBLE', 'Éligible (préparer le contrat)'),
        ('EMBAUCHÉ', 'Embauché'),
        ('REJETÉ', 'Rejeté'),
      ];

  Future<void> _submit() async {
    setState(() => _loading = true);
    try {
      await widget.onSubmit(
        _status,
        _review.text.trim().isEmpty ? null : _review.text.trim(),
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
          _error = 'Erreur lors de la mise à jour.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Statut de la candidature',
      subtitle:
          '${widget.application.candidateName ?? 'Candidat'} · ${widget.application.jobTitle ?? '—'}',
      submitLabel: 'Enregistrer le statut',
      submitIcon: Icons.tune_outlined,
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
          label: 'Nouveau statut',
          value: _status,
          options: _statuses,
          onChanged: (String? v) =>
              setState(() => _status = v ?? widget.application.status),
        ),
        HrField(
          label: 'Note interne',
          controller: _review,
          maxLines: 3,
          hint: 'Appréciation, prochaine étape… (facultatif)',
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Fiche candidat complète à 6 onglets (miroir web L1869-2265) :
// Profil Carrière | Candidatures | Contact | Documents | Analyse IA |
// Historique — avec évaluation recruteur, réaffectation multi-postes et
// téléchargement des documents.
// ─────────────────────────────────────────────────────────────────────────────
class _CandidateDetailSheet extends StatefulWidget {
  const _CandidateDetailSheet({
    required this.profile,
    required this.jobs,
    required this.onRate,
    required this.onReassign,
    required this.onDownloadDocument,
  });

  final HrCandidateProfile profile;
  final List<(String, String)> jobs;
  final Future<void> Function(int stars, String comment) onRate;
  final Future<void> Function(HrCandidateApp app, String newJobId) onReassign;
  final Future<void> Function(HrCandidateDoc doc) onDownloadDocument;

  @override
  State<_CandidateDetailSheet> createState() => _CandidateDetailSheetState();
}

class _CandidateDetailSheetState extends State<_CandidateDetailSheet> {
  // Ordre identique au web (L1883-1890).
  static const List<(String, String)> _tabs = <(String, String)>[
    ('profile', 'Profil Carrière'),
    ('applications', 'Candidatures'),
    ('identity', 'Contact'),
    ('documents', 'Documents'),
    ('ia', 'Analyse IA'),
    ('history', 'Historique'),
  ];

  String _tab = 'identity';
  int _rating = 0;
  final TextEditingController _ratingComment = TextEditingController();

  Map<String, dynamic> get _parsedProfile {
    final Map<String, dynamic>? ap = widget.profile.academicProfile;
    if (ap == null) return const <String, dynamic>{};
    final dynamic raw = ap['pedagogicalExperience'];
    if (raw is String && raw.isNotEmpty) {
      try {
        final dynamic decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) return decoded;
      } catch (_) {
        return const <String, dynamic>{};
      }
    }
    if (raw is Map<String, dynamic>) return raw;
    return const <String, dynamic>{};
  }

  List<String> get _candidateSubjects {
    final dynamic subjects = widget.profile.academicProfile?['subjects'];
    if (subjects is List<dynamic>) {
      return subjects.map((dynamic s) => s.toString()).toList();
    }
    return const <String>[];
  }

  @override
  Widget build(BuildContext context) {
    final HrCandidateProfile c = widget.profile;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        // ⭐ P2 — hauteur réduite du viewInsets pour éviter l'overflow quand
        //    le clavier virtuel s'ouvre (les champs restent accessibles).
        height: MediaQuery.of(context).size.height * 0.86 -
            MediaQuery.of(context).viewInsets.bottom,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 0),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          c.fullName.isEmpty ? 'Candidat' : c.fullName,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy900,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Candidature pour : ${c.jobTitle ?? 'Aucun poste'}',
                          style: const TextStyle(
                            fontSize: 11,
                            color: HelmPalette.graphite500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                    color: HelmPalette.graphite500,
                    tooltip: 'Fermer',
                  ),
                ],
              ),
            ),
            // ── Onglets ──
            SizedBox(
              height: 38,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                scrollDirection: Axis.horizontal,
                itemCount: _tabs.length,
                separatorBuilder: (_, __) => const SizedBox(width: 14),
                itemBuilder: (BuildContext context, int index) {
                  final (String id, String label) = _tabs[index];
                  final bool active = _tab == id;
                  return InkWell(
                    onTap: () => setState(() => _tab = id),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: active
                                ? HelmPalette.navySite
                                : HelmPalette.graphite500,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Container(
                          height: 2,
                          width: 44,
                          color: active
                              ? HelmPalette.navySite
                              : Colors.transparent,
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const Divider(color: HelmPalette.borderLight, height: 8),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (_tab == 'profile') _buildProfileTab(c),
                    if (_tab == 'applications') _buildApplicationsTab(c),
                    if (_tab == 'identity') _buildIdentityTab(c),
                    if (_tab == 'documents') _buildDocumentsTab(c),
                    if (_tab == 'ia') _buildIaTab(c),
                    if (_tab == 'history') _buildHistoryTab(c),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Profil Carrière (pitch + évaluation recruteur) ──
  Widget _buildProfileTab(HrCandidateProfile c) {
    final Map<String, dynamic> parsed = _parsedProfile;
    final String pitch = _asString(parsed['pitch']) ?? '';
    final String linkedin = _asString(parsed['linkedinUrl']) ?? '';
    final List<String> subjects = _candidateSubjects;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            gradient: HelmPalette.brandGradient,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      c.fullName,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Postulant : ${c.jobTitle ?? 'Aucun poste'}',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.85),
                      ),
                    ),
                  ],
                ),
              ),
              if (linkedin.isNotEmpty)
                const Icon(Icons.business_center_outlined,
                    size: 18, color: Colors.white),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (pitch.isNotEmpty) ...<Widget>[
          _DetailCaption('À propos'),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Text(
              pitch,
              style: const TextStyle(
                fontSize: 11,
                color: HelmPalette.graphite700,
                height: 1.5,
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (subjects.isNotEmpty) ...<Widget>[
          _DetailCaption('Compétences clés'),
          Text(
            subjects.join(' · '),
            style: const TextStyle(
                fontSize: 11, color: HelmPalette.graphite700),
          ),
          const SizedBox(height: 12),
        ],
        _DetailCaption('Évaluation recruteur'),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Text(
                    'Note (1-5 étoiles) :',
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: HelmPalette.graphite500,
                    ),
                  ),
                  const SizedBox(width: 8),
                  for (int star = 1; star <= 5; star++)
                    GestureDetector(
                      onTap: () => setState(() => _rating = star),
                      child: Icon(
                        _rating >= star ? Icons.star : Icons.star_border,
                        size: 20,
                        color: _rating >= star
                            ? const Color(0xFFF59E0B)
                            : HelmPalette.borderInput,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _ratingComment,
                maxLines: 2,
                style: const TextStyle(
                    fontSize: 12, color: HelmPalette.graphite900),
                decoration: InputDecoration(
                  hintText: 'Écrire un avis de recrutement…',
                  hintStyle: const TextStyle(
                      fontSize: 11, color: HelmPalette.borderInput),
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white,
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 9),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(HelmRadius.field),
                    borderSide: const BorderSide(color: HelmPalette.borderLight),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(HelmRadius.field),
                    borderSide: const BorderSide(color: HelmPalette.borderLight),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: HrActionChip(
                  label: 'Enregistrer l\u2019évaluation',
                  icon: Icons.save_outlined,
                  onTap: () async {
                    if (_rating == 0) {
                      hrToast(context,
                          'Sélectionnez une note de 1 à 5 étoiles.', error: true);
                      return;
                    }
                    await widget.onRate(_rating, _ratingComment.text.trim());
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Candidatures (multi-postulation + réaffectation) ──
  Widget _buildApplicationsTab(HrCandidateProfile c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _DetailCaption(
            'Toutes les candidatures (${c.applications.length})'),
        if (c.applications.isEmpty)
          const Text(
            'Aucune candidature enregistrée.',
            style: TextStyle(
                fontSize: 10.5,
                fontStyle: FontStyle.italic,
                color: HelmPalette.graphite500),
          )
        else
          for (final HrCandidateApp app in c.applications)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    app.jobTitle ?? 'Poste non spécifié',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: HelmPalette.graphite900,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Statut: ${kApplicationStatusLabels[app.status] ?? app.status} · Score: ${app.score.toInt()}%',
                    style: const TextStyle(
                        fontSize: 10, color: HelmPalette.graphite500),
                  ),
                  if (app.createdAt != null)
                    Text(
                      'Postulé le ${hrDate(app.createdAt)}',
                      style: const TextStyle(
                          fontSize: 9.5, color: HelmPalette.graphite500),
                    ),
                  if ((app.matchDetail ?? '').isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        app.matchDetail!,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 9.5,
                          fontStyle: FontStyle.italic,
                          color: HelmPalette.graphite500,
                        ),
                      ),
                    ),
                  if (app.status == 'EMBAUCHÉ') ...<Widget>[
                    const SizedBox(height: 6),
                    HrActionChip(
                      label: 'Réaffecter',
                      icon: Icons.change_circle_outlined,
                      onTap: () => _openReassignSheet(c, app),
                    ),
                  ],
                ],
              ),
            ),
        const SizedBox(height: 4),
        const Text(
          'Un candidat peut postuler à plusieurs postes. Chaque candidature '
          'suit son propre flux d\u2019entretien/test. La réaffectation permet '
          'd\u2019attribuer un nouveau poste à un staff déjà embauché '
          '(multi-postes).',
          style: TextStyle(
            fontSize: 9.5,
            color: HelmPalette.graphite500,
            height: 1.4,
          ),
        ),
      ],
    );
  }

  void _openReassignSheet(HrCandidateProfile c, HrCandidateApp app) {
    hrShowSheet(
      context,
      builder: (_) => _ReassignSheet(
        candidateName: c.fullName,
        jobs: widget.jobs,
        onSubmit: (String newJobId) async {
          Navigator.of(context).pop();
          await widget.onReassign(app, newJobId);
        },
      ),
    );
  }

  // ── Contact (identité) ──
  Widget _buildIdentityTab(HrCandidateProfile c) {
    final String linkedin = _asString(_parsedProfile['linkedinUrl']) ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        HrInfoRow(label: 'Nom complet', value: c.fullName.isEmpty ? '—' : c.fullName),
        HrInfoRow(
            label: 'Genre',
            value: c.gender == 'F'
                ? 'Féminin'
                : c.gender == 'M'
                    ? 'Masculin'
                    : (c.gender ?? '—')),
        HrInfoRow(label: 'Email', value: c.email ?? 'Non renseigné'),
        HrInfoRow(label: 'Téléphone', value: c.phone ?? 'Non renseigné'),
        HrInfoRow(label: 'Adresse', value: c.address ?? 'Non renseignée'),
        HrInfoRow(label: 'Poste visé', value: c.jobTitle ?? 'Aucun poste'),
        HrInfoRow(label: 'Date de dépôt', value: hrDate(c.createdAt)),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: <Widget>[
              const SizedBox(
                width: 118,
                child: Text(
                  'Statut',
                  style: TextStyle(
                      fontSize: 11, color: HelmPalette.graphite500),
                ),
              ),
              hrBadge(kApplicationStatusBadges, c.status.toUpperCase()),
            ],
          ),
        ),
        if (linkedin.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: <Widget>[
                const Icon(Icons.business_center_outlined,
                    size: 14, color: Color(0xFF0A66C2)),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    linkedin,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0A66C2),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  // ── Documents (téléchargeables → partage système) ──
  Widget _buildDocumentsTab(HrCandidateProfile c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _DetailCaption('Documents du candidat'),
        if (c.documents.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: Text(
              'Aucun document téléchargé pour ce candidat.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 10.5,
                fontStyle: FontStyle.italic,
                color: HelmPalette.graphite500,
              ),
            ),
          )
        else
          for (final HrCandidateDoc doc in c.documents)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: HelmPalette.borderLight),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.description_outlined,
                      size: 18, color: HelmPalette.navy700),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          kCandidateDocLabels[doc.documentType] ??
                              doc.documentType ??
                              'Document',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900,
                          ),
                        ),
                        Text(
                          '${doc.fileName ?? 'fichier'}'
                          '${doc.fileSize != null ? ' · ${_fileSizeLabel(doc.fileSize!)}' : ''}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 9.5, color: HelmPalette.graphite500),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  HrActionChip(
                    label: 'Ouvrir',
                    icon: Icons.open_in_new_outlined,
                    onTap: () async {
                      await widget.onDownloadDocument(doc);
                    },
                  ),
                ],
              ),
            ),
      ],
    );
  }

  // ── Analyse IA (scores HTIP) ──
  Widget _buildIaTab(HrCandidateProfile c) {
    final HrCandidateApp? app = c.primaryApp;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFEEF2FF),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.navy700.withValues(alpha: 0.2)),
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text(
                      'SCORE FINAL (COMPOSITE)',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w900,
                        color: HelmPalette.navy700,
                        letterSpacing: 1,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${c.finalScore}%',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: c.finalScore >= 50
                            ? HelmPalette.navy700
                            : HelmPalette.crimson600,
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: Text(
                  c.scoreBreakdown ?? '',
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    fontSize: 9.5,
                    color: HelmPalette.graphite500,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: _IaScoreBox(
                label: 'Score Documents',
                value: '${(app?.score ?? c.finalScore).toInt()}%',
                sub: 'CV / Lettre / Correspondance',
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _IaScoreBox(
                label: 'Score Entretien',
                value: c.interviewScore != null ? '${c.interviewScore}%' : '—',
                sub: 'Note réelle',
                accent: const Color(0xFF6D28D9),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _IaScoreBox(
                label: 'Score Test',
                value: c.testScore != null ? '${c.testScore}%' : '—',
                sub: 'Note réelle',
                accent: const Color(0xFFB45309),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: _IaScoreBox(
                  label: 'Score CV',
                  value: '${(app?.scoreCV ?? 0).toInt()}%'),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _IaScoreBox(
                  label: 'Score Lettre',
                  value: '${(app?.scoreLetter ?? 0).toInt()}%'),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: _IaScoreBox(
                  label: 'Correspondance',
                  value: '${(app?.scoreMatching ?? 0).toInt()}%',
                  accent: HelmPalette.navy700),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _DetailCaption('Détail de la correspondance'),
        Text(
          (c.matchDetail ?? '').isEmpty
              ? 'En attente d\u2019évaluation IA.'
              : c.matchDetail!,
          style: const TextStyle(
            fontSize: 11,
            color: HelmPalette.graphite700,
            height: 1.45,
          ),
        ),
        if (c.risks != null && c.risks != 'Aucun') ...<Widget>[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Icon(Icons.warning_amber_outlined,
                    size: 15, color: Color(0xFFB45309)),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Risques détectés : ${c.risks}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF92400E),
                        ),
                      ),
                      if ((c.riskDetail ?? '').isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            c.riskDetail!,
                            style: const TextStyle(
                              fontSize: 9.5,
                              color: Color(0xFF92400E),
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
      ],
    );
  }

  // ── Historique ──
  Widget _buildHistoryTab(HrCandidateProfile c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _DetailCaption('Historique du dossier'),
        if (c.history.isEmpty)
          const Text(
            'Aucun évènement enregistré.',
            style: TextStyle(
                fontSize: 10.5,
                fontStyle: FontStyle.italic,
                color: HelmPalette.graphite500),
          )
        else
          for (final Map<String, dynamic> h in c.history)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: const BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: HelmPalette.borderLight),
                ),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          _asString(h['action']) ?? 'Évènement',
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900,
                          ),
                        ),
                        Text(
                          'Par ${_asString(h['user']) ?? 'Système'}',
                          style: const TextStyle(
                              fontSize: 9.5, color: HelmPalette.graphite500),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    _asString(h['date']) ?? '',
                    style: const TextStyle(
                        fontSize: 9.5, color: HelmPalette.graphite500),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}

/// Sous-titre de section de la fiche candidat.
class _DetailCaption extends StatelessWidget {
  const _DetailCaption(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text.toUpperCase(),
        style: const TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.w900,
          color: HelmPalette.navy700,
          letterSpacing: 1,
        ),
      ),
    );
  }
}

/// Boîte de score IA compacte.
class _IaScoreBox extends StatelessWidget {
  const _IaScoreBox({
    required this.label,
    required this.value,
    this.sub,
    this.accent,
  });

  final String label;
  final String value;
  final String? sub;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final Color tone = accent ?? HelmPalette.graphite900;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        children: <Widget>[
          Text(
            label.toUpperCase(),
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 8.5,
              fontWeight: FontWeight.w900,
              color: HelmPalette.graphite500,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: tone,
            ),
          ),
          if (sub != null) ...<Widget>[
            const SizedBox(height: 2),
            Text(
              sub!,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 8.5, color: HelmPalette.borderInput),
            ),
          ],
        ],
      ),
    );
  }
}

String _fileSizeLabel(int bytes) {
  if (bytes > 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} Mo';
  }
  return '${(bytes / 1024).round()} Ko';
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « réaffectation » (POST applications/:id/reassign — choix du poste).
// ─────────────────────────────────────────────────────────────────────────────
class _ReassignSheet extends StatefulWidget {
  const _ReassignSheet({
    required this.candidateName,
    required this.jobs,
    required this.onSubmit,
  });

  final String candidateName;
  final List<(String, String)> jobs;
  final Future<void> Function(String newJobId) onSubmit;

  @override
  State<_ReassignSheet> createState() => _ReassignSheetState();
}

class _ReassignSheetState extends State<_ReassignSheet> {
  String? _jobId;
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_jobId == null) {
      setState(() => _error = 'Sélectionnez le nouveau poste.');
      return;
    }
    setState(() => _loading = true);
    try {
      await widget.onSubmit(_jobId!);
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
          _error = 'Erreur lors de la réaffectation.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Réaffecter le staff',
      subtitle: '${widget.candidateName} — attribuer un nouveau poste (multi-postes)',
      submitLabel: 'Réaffecter',
      submitIcon: Icons.change_circle_outlined,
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
          label: 'Nouveau poste',
          value: _jobId,
          options: widget.jobs,
          onChanged: (String? v) => setState(() => _jobId = v),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « enregistrer une candidature » (POST candidates + POST applications,
// miroir du modal web L1800-1867).
// ─────────────────────────────────────────────────────────────────────────────
class _CandidateCreateSheet extends StatefulWidget {
  const _CandidateCreateSheet({
    required this.jobs,
    required this.onSubmit,
  });

  final List<HrJobOffer> jobs;
  final Future<void> Function(
      Map<String, dynamic> candidatePayload, String? jobId, String initialStatus) onSubmit;

  @override
  State<_CandidateCreateSheet> createState() => _CandidateCreateSheetState();
}

class _CandidateCreateSheetState extends State<_CandidateCreateSheet> {
  final TextEditingController _firstName = TextEditingController();
  final TextEditingController _lastName = TextEditingController();
  final TextEditingController _email = TextEditingController();
  final TextEditingController _phone = TextEditingController();
  final TextEditingController _address = TextEditingController();
  String _gender = 'M';
  String? _jobId;
  String _initialStatus = 'NOUVEAU';
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_firstName.text.trim().isEmpty || _lastName.text.trim().isEmpty) {
      setState(() => _error = 'Le prénom et le nom sont obligatoires.');
      return;
    }
    if (_email.text.trim().isEmpty || !_email.text.contains('@')) {
      setState(() => _error = 'Saisissez un email valide.');
      return;
    }
    if (_phone.text.trim().isEmpty) {
      setState(() => _error = 'Le téléphone est obligatoire.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(<String, dynamic>{
        'firstName': _firstName.text.trim(),
        'lastName': _lastName.text.trim(),
        'email': _email.text.trim(),
        'phone': _phone.text.trim(),
        if (_address.text.trim().isNotEmpty) 'address': _address.text.trim(),
        'gender': _gender,
      }, _jobId, _initialStatus);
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
          _error = 'Erreur lors de l\u2019enregistrement du candidat.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Enregistrer une candidature',
      subtitle: 'Crée le dossier candidat puis rattache une offre d\u2019emploi',
      submitLabel: 'Enregistrer',
      submitIcon: Icons.person_add_alt_1_outlined,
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
        HrField(label: 'Prénom', controller: _firstName, hint: 'Ex. : Awa'),
        HrField(label: 'Nom', controller: _lastName, hint: 'Ex. : Traoré'),
        HrField(
            label: 'Email',
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            hint: 'candidat@example.com'),
        HrField(
            label: 'Téléphone',
            controller: _phone,
            keyboardType: TextInputType.phone,
            hint: '+229 …'),
        HrField(label: 'Adresse', controller: _address, hint: 'Ville, quartier…'),
        HrSelectField(
          label: 'Genre',
          value: _gender,
          options: const <(String, String)>[
            ('M', 'Masculin'),
            ('F', 'Féminin'),
          ],
          onChanged: (String? v) => setState(() => _gender = v ?? 'M'),
        ),
        HrSelectField(
          label: 'Associer à l\u2019offre',
          value: _jobId,
          options: <(String, String)>[
            for (final HrJobOffer j in widget.jobs) (j.id, j.title ?? 'Offre'),
          ],
          onChanged: (String? v) => setState(() => _jobId = v),
        ),
        HrSelectField(
          label: 'Statut initial',
          value: _initialStatus,
          options: const <(String, String)>[
            ('NOUVEAU', 'Nouveau'),
            ('EN_COURS', 'En cours d\u2019examen'),
            ('ENTRETIEN', 'Entretien'),
          ],
          onChanged: (String? v) => setState(() => _initialStatus = v ?? 'NOUVEAU'),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « entretien » (CreateInterviewDto / UpdateInterviewDto) — types
// RH/Technique/Direction/Pédagogique, formats Présentiel/Visio/Téléphone,
// évaluateur choisi depuis GET /hr/staff, score, commentaires, lien Meet ou
// numéro selon le format (miroir web L2398-2570).
// ─────────────────────────────────────────────────────────────────────────────
class _InterviewFormSheet extends StatefulWidget {
  const _InterviewFormSheet({
    required this.candidates,
    required this.onSubmit,
    this.interview,
    this.staffOptions = const <(String, String)>[],
    this.defaultFormat,
    this.defaultEvaluator,
    this.defaultDelayHr = 48,
    this.tenantAddress = '',
  });

  final List<HrRecruitmentItem> candidates;
  final HrInterview? interview;
  final List<(String, String)> staffOptions;
  final String? defaultFormat;
  final String? defaultEvaluator;
  final int defaultDelayHr;
  final String tenantAddress;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_InterviewFormSheet> createState() => _InterviewFormSheetState();
}

class _InterviewFormSheetState extends State<_InterviewFormSheet> {
  late final HrInterview? _interview = widget.interview;
  late String? _candidateId = _interview?.candidateId;
  late String _type = _interview?.type ?? 'RH';
  late String _format =
      _interview?.format ?? widget.defaultFormat ?? 'Visioconférence';
  String? _evaluatorChoice;
  late final TextEditingController _date = TextEditingController(
      text: _interview?.date ??
          DateTime.now()
              .add(Duration(hours: widget.defaultDelayHr))
              .toIso8601String()
              .substring(0, 10));
  late final TextEditingController _time =
      TextEditingController(text: _interview?.time ?? '10:00');
  late final TextEditingController _evaluator = TextEditingController(
      text: _interview?.evaluator ?? widget.defaultEvaluator ?? '');
  late final TextEditingController _score = TextEditingController(
      text: '${_interview?.score.toInt() ?? 0}');
  late final TextEditingController _comments =
      TextEditingController(text: _interview?.comments ?? '');
  late final TextEditingController _meetingLink =
      TextEditingController(text: _interview?.meetingLink ?? '');
  late final TextEditingController _phoneNumber =
      TextEditingController(text: _interview?.phoneNumber ?? '');
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_candidateId == null || _candidateId!.isEmpty) {
      setState(() => _error = 'Sélectionnez le candidat.');
      return;
    }
    if (_evaluator.text.trim().isEmpty) {
      setState(() => _error = 'Indiquez l\u2019évaluateur.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(<String, dynamic>{
        'candidateId': _candidateId,
        'type': _type,
        'date': _date.text.trim(),
        'time': _time.text.trim(),
        'format': _format,
        'evaluator': _evaluator.text.trim(),
        'score': int.tryParse(_score.text.trim()) ?? 0,
        if (_comments.text.trim().isNotEmpty) 'comments': _comments.text.trim(),
        if (_format == 'Visioconférence' && _meetingLink.text.trim().isNotEmpty)
          'meetingLink': _meetingLink.text.trim(),
        if (_format == 'Téléphone' && _phoneNumber.text.trim().isNotEmpty)
          'phoneNumber': _phoneNumber.text.trim(),
      });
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
          _error = 'Erreur lors de l\u2019enregistrement de l\u2019entretien.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool hasStaff = widget.staffOptions.isNotEmpty;
    return HrSheetShell(
      title: _interview == null
          ? 'Programmer un entretien'
          : 'Modifier l\u2019entretien',
      subtitle: 'Le candidat est notifié par e-mail (comme le web)',
      submitLabel: _interview == null ? 'Programmer' : 'Enregistrer',
      submitIcon: Icons.event_outlined,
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
          label: 'Candidat',
          value: _candidateId,
          options: widget.candidates
              .map((HrRecruitmentItem c) =>
                  (c.id, c.staffName ?? c.title ?? 'Candidat'))
              .toList(),
          onChanged: (String? v) => setState(() => _candidateId = v),
        ),
        HrSelectField(
          label: 'Type d\u2019entretien',
          value: _type,
          options: kInterviewTypeOptions,
          onChanged: (String? v) => setState(() => _type = v ?? 'RH'),
        ),
        HrSelectField(
          label: 'Format',
          value: _format,
          options: kInterviewFormatOptions,
          onChanged: (String? v) => setState(() => _format = v ?? 'Visioconférence'),
        ),
        HrDateField(label: 'Date', controller: _date),
        HrField(label: 'Heure', controller: _time, hint: 'HH:mm'),
        HrField(
            label: 'Score (RH/Tech)',
            controller: _score,
            keyboardType: TextInputType.number,
            hint: '0-100'),
        if (hasStaff) ...<Widget>[
          HrSelectField(
            label: 'Évaluateur (RH/Manager)',
            value: _evaluatorChoice,
            options: <(String, String)>[
              for (final (String, String) o in widget.staffOptions) o,
              ('__custom__', 'Autre évaluateur (saisie libre)'),
            ],
            onChanged: (String? v) {
              setState(() {
                _evaluatorChoice = v;
                if (v != null && v != '__custom__') {
                  _evaluator.text = v;
                }
                if (v == '__custom__') {
                  _evaluator.text = '';
                }
              });
            },
          ),
          if (_evaluatorChoice == '__custom__')
            HrField(
                label: 'Évaluateur (libre)',
                controller: _evaluator,
                hint: 'Nom de l\u2019évaluateur'),
        ] else
          HrField(
              label: 'Évaluateur',
              controller: _evaluator,
              hint: 'Nom de l\u2019évaluateur'),
        HrField(
          label: 'Commentaires',
          controller: _comments,
          maxLines: 3,
          hint: 'Notes de préparation…',
        ),
        if (_format == 'Visioconférence')
          HrField(
            label: 'Lien de la réunion (Google Meet / Zoom)',
            controller: _meetingLink,
            hint: 'https://meet.google.com/…',
          ),
        if (_format == 'Téléphone')
          HrField(
            label: 'Numéro de téléphone',
            controller: _phoneNumber,
            keyboardType: TextInputType.phone,
            hint: '+229 …',
          ),
        if (_format == 'Présentiel')
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: Text(
              'L\u2019adresse de l\u2019établissement '
              '(${widget.tenantAddress.isEmpty ? 'non configurée' : widget.tenantAddress}) '
              'sera automatiquement incluse dans l\u2019email envoyé au candidat.',
              style: const TextStyle(
                fontSize: 10,
                color: HelmPalette.graphite500,
                height: 1.4,
              ),
            ),
          ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « validation d'entretien » (PUT interviews/:id/validate — miroir web
// L2572-2634 : résultat, score /100, retour).
// ─────────────────────────────────────────────────────────────────────────────
class _InterviewValidateSheet extends StatefulWidget {
  const _InterviewValidateSheet({required this.interview, required this.onSubmit});

  final HrInterview interview;
  final Future<void> Function(String result, num score, String feedback) onSubmit;

  @override
  State<_InterviewValidateSheet> createState() =>
      _InterviewValidateSheetState();
}

class _InterviewValidateSheetState extends State<_InterviewValidateSheet> {
  late String _result = widget.interview.result ?? 'RÉUSSI';
  late final TextEditingController _score =
      TextEditingController(text: '${widget.interview.score.toInt()}');
  // ⭐ widget inaccessible dans un initialiseur de champ non-late : _feedback
  // devient late final (même motif que _score ci-dessus).
  late final TextEditingController _feedback = TextEditingController(
      text: widget.interview.feedback ?? '');
  bool _loading = false;
  String? _error;

  bool get _alreadyDone => widget.interview.status == 'TERMINÉ';

  Future<void> _submit() async {
    setState(() => _loading = true);
    try {
      await widget.onSubmit(
        _result,
        int.tryParse(_score.text.trim()) ?? 0,
        _feedback.text.trim(),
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
          _error = 'Erreur lors de la validation de l\u2019entretien.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: _alreadyDone ? 'Modifier le résultat' : 'Valider l\u2019entretien',
      subtitle:
          '${widget.interview.candidateName ?? 'Candidat'} · ${widget.interview.type ?? 'Entretien'}',
      submitLabel:
          _alreadyDone ? 'Enregistrer les modifications' : 'Valider l\u2019entretien',
      submitIcon: Icons.check_circle_outline,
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
          label: 'Résultat de l\u2019entretien',
          value: _result,
          options: const <(String, String)>[
            ('RÉUSSI', 'Réussi / Validé'),
            ('ÉCHOUÉ', 'Échoué / Non retenu'),
            ('EN_ATTENTE', 'En attente'),
          ],
          onChanged: (String? v) => setState(() => _result = v ?? 'RÉUSSI'),
        ),
        HrField(
          label: 'Score (/100)',
          controller: _score,
          keyboardType: TextInputType.number,
          hint: '0-100',
        ),
        HrField(
          label: 'Retour / Commentaires',
          controller: _feedback,
          maxLines: 4,
          hint: 'Points forts, points à améliorer…',
        ),
        if (_result == 'RÉUSSI' && !_alreadyDone)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: HelmPalette.navy700.withValues(alpha: 0.2)),
            ),
            child: const Text(
              'Le statut de la candidature sera automatiquement avancé à '
              '« Entretien », rendant le candidat éligible pour l\u2019embauche.',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: HelmPalette.navy700,
                height: 1.4,
              ),
            ),
          ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile questionnaire (miroir TestQuestionnaireManager L177-311) : expansion,
// publication, modification, suppression, envoi au candidat, réponses reçues
// avec notation.
// ─────────────────────────────────────────────────────────────────────────────
class _QuestionnaireTile extends StatelessWidget {
  const _QuestionnaireTile({
    required this.questionnaire,
    required this.expanded,
    required this.responses,
    required this.onToggle,
    required this.onEdit,
    required this.onPublish,
    required this.onDelete,
    required this.onSend,
    required this.onScore,
  });

  final HrQuestionnaire questionnaire;
  final bool expanded;
  final List<HrQuestionnaireResponse> responses;
  final VoidCallback onToggle;
  final VoidCallback onEdit;
  final VoidCallback onPublish;
  final VoidCallback onDelete;
  final VoidCallback onSend;
  final ValueChanged<HrQuestionnaireResponse> onScore;

  @override
  Widget build(BuildContext context) {
    final HrQuestionnaire q = questionnaire;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        children: <Widget>[
          InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.all(11),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    expanded
                        ? Icons.expand_less
                        : Icons.expand_more,
                    size: 18,
                    color: HelmPalette.graphite500,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: <Widget>[
                            Text(
                              q.title ?? 'Questionnaire',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: HelmPalette.graphite900,
                              ),
                            ),
                            if (q.testType != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEFF6FF),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  q.testType!,
                                  style: const TextStyle(
                                    fontSize: 8.5,
                                    fontWeight: FontWeight.w800,
                                    color: HelmPalette.navy700,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${q.durationMinutes} min · ${q.questions.length} question${q.questions.length != 1 ? 's' : ''} · Seuil: ${q.passingScore}% · Max: ${q.maxScore}',
                          style: const TextStyle(
                              fontSize: 9.5, color: HelmPalette.graphite500),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  hrBadge(kQuestionnaireStatusBadges, q.status.toUpperCase()),
                ],
              ),
            ),
          ),
          if (expanded) ...<Widget>[
            const Divider(color: HelmPalette.borderLight, height: 1),
            Padding(
              padding: const EdgeInsets.all(11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'QUESTIONS',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite500,
                      letterSpacing: 1,
                    ),
                  ),
                  const SizedBox(height: 6),
                  for (int i = 0; i < q.questions.length; i++)
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Q${i + 1}. ${_asString(q.questions[i]['question']) ?? '—'}',
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: HelmPalette.graphite700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Type: ${_asString(q.questions[i]['type']) ?? '—'} · Points: ${_asString(q.questions[i]['points']) ?? '1'}'
                            '${(q.questions[i]['options'] as List<dynamic>?) != null ? ' · ${(q.questions[i]['options'] as List<dynamic>).length} options' : ''}',
                            style: const TextStyle(
                                fontSize: 9, color: HelmPalette.graphite500),
                          ),
                        ],
                      ),
                    ),
                  if (q.status == 'PUBLISHED') ...<Widget>[
                    const SizedBox(height: 6),
                    HrActionChip(
                      label: 'Envoyer à un candidat',
                      icon: Icons.send_outlined,
                      onTap: onSend,
                    ),
                  ],
                  const SizedBox(height: 10),
                  const Text(
                    'RÉPONSES REÇUES',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      color: HelmPalette.graphite500,
                      letterSpacing: 1,
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (responses.isEmpty)
                    const Text(
                      'Aucune réponse pour le moment.',
                      style: TextStyle(
                          fontSize: 9.5, color: HelmPalette.graphite500),
                    )
                  else
                    for (final HrQuestionnaireResponse r in responses)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: HelmPalette.borderLight),
                        ),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    r.candidateName ?? 'Candidat',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w800,
                                      color: HelmPalette.graphite900,
                                    ),
                                  ),
                                  Text(
                                    '${r.candidateEmail ?? '—'}'
                                    '${r.autoScorePercent != null ? ' · Score auto: ${r.autoScorePercent!.round()}%' : ''}'
                                    '${r.recruiterScore != null ? ' · Note: ${r.recruiterScore!.round()}/100' : ''}',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 9.5,
                                        color: HelmPalette.graphite500),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 6),
                            hrBadge(kTestResponseStatusBadges,
                                r.status.toUpperCase()),
                            if (r.status == 'SUBMITTED') ...<Widget>[
                              const SizedBox(width: 6),
                              HrActionChip(
                                label: r.recruiterScore != null
                                    ? 'Modifier note'
                                    : 'Voir & Noter',
                                icon: Icons.rate_review_outlined,
                                onTap: () => onScore(r),
                              ),
                            ],
                          ],
                        ),
                      ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      if (q.status == 'DRAFT')
                        HrActionChip(
                            label: 'Publier',
                            icon: Icons.play_arrow_outlined,
                            onTap: onPublish),
                      HrActionChip(
                          label: 'Modifier',
                          icon: Icons.edit_outlined,
                          onTap: onEdit),
                      HrActionChip(
                          label: 'Supprimer',
                          icon: Icons.delete_outline,
                          danger: true,
                          onTap: onDelete),
                    ],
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

// ─────────────────────────────────────────────────────────────────────────────
// Brouillon d'une question du questionnaire éditeur.
// ─────────────────────────────────────────────────────────────────────────────
class _QuestionDraft {
  _QuestionDraft({
    required this.type,
    // ⭐ pas de champ instance « question » : paramètre nommé simple,
    // consommé par l'initialiseur (text = TextEditingController).
    required String question,
    required this.options,
    required this.correct,
    required this.points,
    String? id,
  })  : id = id ?? 'q_${DateTime.now().millisecondsSinceEpoch}${_seq++}',
        text = TextEditingController(text: question);

  static int _seq = 0;

  final String id;
  String type;
  List<String> options;
  List<int> correct;
  int points;
  final TextEditingController text;
  final List<TextEditingController> optionControllers =
      <TextEditingController>[];

  static _QuestionDraft blank() => _QuestionDraft(
        type: 'SINGLE_CHOICE',
        question: '',
        options: <String>['', ''],
        correct: <int>[],
        points: 1,
      )..syncControllers();

  static _QuestionDraft fromMap(Map<String, dynamic> q) {
    final List<String> opts =
        (q['options'] as List<dynamic>? ?? const <dynamic>[])
            .map((dynamic e) => e.toString())
            .toList();
    final List<int> correct =
        (q['correctAnswers'] as List<dynamic>? ?? const <dynamic>[])
            .map((dynamic e) => e is int ? e : (int.tryParse('$e') ?? 0))
            .toList();
    return _QuestionDraft(
      id: _asString(q['id']),
      type: _asString(q['type']) ?? 'SINGLE_CHOICE',
      question: _asString(q['question']) ?? '',
      options: opts,
      correct: correct,
      points: q['points'] is num ? (q['points'] as num).toInt() : 1,
    )..syncControllers();
  }

  bool get hasOptions =>
      type == 'SINGLE_CHOICE' ||
      type == 'MULTIPLE_CHOICE' ||
      type == 'TRUE_FALSE';

  void syncControllers() {
    for (final TextEditingController c in optionControllers) {
      c.dispose();
    }
    optionControllers.clear();
    for (final String o in options) {
      optionControllers.add(TextEditingController(text: o));
    }
  }

  Map<String, dynamic> toPayload() {
    return <String, dynamic>{
      'id': id,
      'type': type,
      'question': text.text.trim(),
      'points': points,
      if (hasOptions)
        'options': <String>[
          for (final TextEditingController c in optionControllers) c.text,
        ],
      if (hasOptions) 'correctAnswers': List<int>.from(correct),
    };
  }

  void dispose() {
    text.dispose();
    for (final TextEditingController c in optionControllers) {
      c.dispose();
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Éditeur de questionnaire (miroir QuestionnaireEditor web L349-543) : titre,
// type, durée, score max/min, description, consignes + éditeur de questions
// (types QCM/Vrai-Faux/Texte, options avec réponses correctes, points).
// ─────────────────────────────────────────────────────────────────────────────
class _QuestionnaireEditorSheet extends StatefulWidget {
  const _QuestionnaireEditorSheet({
    required this.onSave,
    this.questionnaire,
  });

  final HrQuestionnaire? questionnaire;
  final Future<void> Function(Map<String, dynamic> payload) onSave;

  @override
  State<_QuestionnaireEditorSheet> createState() =>
      _QuestionnaireEditorSheetState();
}

class _QuestionnaireEditorSheetState extends State<_QuestionnaireEditorSheet> {
  late final HrQuestionnaire? _q = widget.questionnaire;
  late final TextEditingController _title =
      TextEditingController(text: _q?.title ?? '');
  late final TextEditingController _description =
      TextEditingController(text: _q?.description ?? '');
  late final TextEditingController _instructions =
      TextEditingController(text: _q?.instructions ?? '');
  late String _testType = _q?.testType ?? 'Technique';
  late final TextEditingController _duration = TextEditingController(
      text: '${_q?.durationMinutes ?? 30}');
  late final TextEditingController _maxScore =
      TextEditingController(text: '${_q?.maxScore ?? 100}');
  late final TextEditingController _passingScore =
      TextEditingController(text: '${_q?.passingScore ?? 60}');
  late final List<_QuestionDraft> _questions = _q == null
      ? <_QuestionDraft>[]
      : _q.questions.map(_QuestionDraft.fromMap).toList();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    for (final _QuestionDraft d in _questions) {
      d.dispose();
    }
    super.dispose();
  }

  void _addQuestion() {
    setState(() => _questions.add(_QuestionDraft.blank()));
  }

  void _removeQuestion(int index) {
    setState(() {
      _questions[index].dispose();
      _questions.removeAt(index);
    });
  }

  void _changeType(int index, String type) {
    final _QuestionDraft q = _questions[index];
    setState(() {
      q.type = type;
      if (type == 'TRUE_FALSE') {
        q.options = <String>['Vrai', 'Faux'];
        q.correct = <int>[];
        q.syncControllers();
      } else if (type == 'SINGLE_CHOICE' || type == 'MULTIPLE_CHOICE') {
        if (q.optionControllers.length < 2) {
          q.options = <String>['', ''];
          q.syncControllers();
        }
        q.correct = <int>[];
      } else {
        q.options = <String>[];
        q.correct = <int>[];
        q.syncControllers();
      }
    });
  }

  void _toggleCorrect(int index, int optionIndex) {
    final _QuestionDraft q = _questions[index];
    setState(() {
      if (q.type == 'SINGLE_CHOICE' || q.type == 'TRUE_FALSE') {
        q.correct = <int>[optionIndex];
      } else {
        final List<int> next = List<int>.from(q.correct);
        if (next.contains(optionIndex)) {
          next.remove(optionIndex);
        } else {
          next.add(optionIndex);
        }
        q.correct = next;
      }
    });
  }

  void _addOption(int index) {
    final _QuestionDraft q = _questions[index];
    setState(() {
      q.options = <String>[...q.options, ''];
      q.optionControllers.add(TextEditingController());
    });
  }

  void _removeOption(int index, int optionIndex) {
    final _QuestionDraft q = _questions[index];
    setState(() {
      q.optionControllers[optionIndex].dispose();
      q.optionControllers.removeAt(optionIndex);
      final List<int> next = <int>[
        for (final int c in q.correct)
          c == optionIndex ? -1 : (c > optionIndex ? c - 1 : c),
      ].where((int c) => c >= 0).toList();
      q.correct = next;
    });
  }

  Future<void> _submit() async {
    if (_title.text.trim().isEmpty || _questions.isEmpty) {
      setState(() => _error = 'Titre et au moins une question requis');
      return;
    }
    for (final _QuestionDraft q in _questions) {
      if (q.text.text.trim().isEmpty) {
        setState(() => _error = 'Toutes les questions doivent avoir un texte');
        return;
      }
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSave(<String, dynamic>{
        'title': _title.text.trim(),
        'description': _description.text.trim(),
        'testType': _testType,
        'durationMinutes': int.tryParse(_duration.text.trim()) ?? 30,
        'passingScore': int.tryParse(_passingScore.text.trim()) ?? 60,
        'maxScore': int.tryParse(_maxScore.text.trim()) ?? 100,
        'instructions': _instructions.text.trim(),
        'questions': <Map<String, dynamic>>[
          for (final _QuestionDraft q in _questions) q.toPayload(),
        ],
      });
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
          _error = 'Erreur lors de la sauvegarde du questionnaire.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SizedBox(
        // ⭐ P2 — hauteur réduite du viewInsets pour éviter l'overflow quand
        //    le clavier virtuel s'ouvre (les champs restent accessibles).
        height: MediaQuery.of(context).size.height * 0.88 -
            MediaQuery.of(context).viewInsets.bottom,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 0),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      _q == null ? 'Nouveau test' : 'Modifier le test',
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.navy900,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                    color: HelmPalette.graphite500,
                    tooltip: 'Fermer',
                  ),
                ],
              ),
            ),
            const Divider(color: HelmPalette.borderLight, height: 20),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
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
                    HrField(
                        label: 'Titre du test',
                        controller: _title,
                        hint: 'Ex : Test de compétences pédagogiques'),
                    HrSelectField(
                      label: 'Type de test',
                      value: _testType,
                      options: kQuestionnaireTypeOptions,
                      onChanged: (String? v) =>
                          setState(() => _testType = v ?? 'Technique'),
                    ),
                    HrField(
                        label: 'Durée (min)',
                        controller: _duration,
                        keyboardType: TextInputType.number,
                        hint: '1-180'),
                    HrField(
                        label: 'Score max',
                        controller: _maxScore,
                        keyboardType: TextInputType.number,
                        hint: '100'),
                    HrField(
                        label: 'Score min (%)',
                        controller: _passingScore,
                        keyboardType: TextInputType.number,
                        hint: '60'),
                    HrField(
                        label: 'Description',
                        controller: _description,
                        maxLines: 2,
                        hint: 'Description du test (optionnel)'),
                    HrField(
                        label: 'Consignes pour le candidat',
                        controller: _instructions,
                        maxLines: 2,
                        hint: 'Ex : Lisez attentivement chaque question…'),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            'QUESTIONS (${_questions.length})',
                            style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w900,
                              color: HelmPalette.graphite500,
                              letterSpacing: 1,
                            ),
                          ),
                        ),
                        HrActionChip(
                            label: 'Ajouter',
                            icon: Icons.add_outlined,
                            onTap: _addQuestion),
                      ],
                    ),
                    const SizedBox(height: 8),
                    for (int i = 0; i < _questions.length; i++)
                      _buildQuestionEditor(i),
                    const SizedBox(height: 14),
                    GradientButton(
                      label: 'Sauvegarder',
                      icon: Icons.save_outlined,
                      loading: _loading,
                      onPressed: _loading ? null : _submit,
                    ),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuestionEditor(int index) {
    final _QuestionDraft q = _questions[index];
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  'Question ${index + 1}',
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.graphite500,
                  ),
                ),
              ),
              HrActionChip(
                  label: 'Retirer',
                  icon: Icons.delete_outline,
                  danger: true,
                  onTap: () => _removeQuestion(index)),
            ],
          ),
          const SizedBox(height: 6),
          TextField(
            controller: q.text,
            style: const TextStyle(fontSize: 12, color: HelmPalette.graphite900),
            decoration: InputDecoration(
              hintText: 'Texte de la question',
              hintStyle: const TextStyle(
                  fontSize: 11, color: HelmPalette.borderInput),
              isDense: true,
              filled: true,
              fillColor: Colors.white,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(HelmRadius.field),
                borderSide: const BorderSide(color: HelmPalette.borderLight),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(HelmRadius.field),
                borderSide: const BorderSide(color: HelmPalette.borderLight),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                flex: 3,
                child: HrSelectField(
                  label: 'Type',
                  value: q.type,
                  options: kQuestionTypeOptions,
                  onChanged: (String? v) => _changeType(index, v ?? 'SINGLE_CHOICE'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 1,
                child: HrField(
                  label: 'Points',
                  controller: TextEditingController(text: '${q.points}'),
                  keyboardType: TextInputType.number,
                ),
              ),
            ],
          ),
          if (q.hasOptions) ...<Widget>[
            const SizedBox(height: 4),
            for (int oi = 0; oi < q.optionControllers.length; oi++)
              Row(
                children: <Widget>[
                  GestureDetector(
                    onTap: () => _toggleCorrect(index, oi),
                    child: Icon(
                      q.type == 'MULTIPLE_CHOICE'
                          ? (q.correct.contains(oi)
                              ? Icons.check_box
                              : Icons.check_box_outline_blank)
                          : (q.correct.contains(oi)
                              ? Icons.radio_button_checked
                              : Icons.radio_button_unchecked),
                      size: 18,
                      color: q.correct.contains(oi)
                          ? const Color(0xFF16A34A)
                          : HelmPalette.borderInput,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: q.optionControllers[oi],
                      style: const TextStyle(
                          fontSize: 12, color: HelmPalette.graphite900),
                      decoration: InputDecoration(
                        hintText: 'Option ${oi + 1}',
                        hintStyle: const TextStyle(
                            fontSize: 11, color: HelmPalette.borderInput),
                        isDense: true,
                        filled: true,
                        fillColor: Colors.white,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(HelmRadius.field),
                          borderSide:
                              const BorderSide(color: HelmPalette.borderLight),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(HelmRadius.field),
                          borderSide:
                              const BorderSide(color: HelmPalette.borderLight),
                        ),
                      ),
                    ),
                  ),
                  if (q.type != 'TRUE_FALSE')
                    GestureDetector(
                      onTap: () => _removeOption(index, oi),
                      child: const Padding(
                        padding: EdgeInsets.only(left: 8),
                        child: Icon(Icons.close,
                            size: 15, color: HelmPalette.crimson600),
                      ),
                    ),
                ],
              ),
            if (q.type != 'TRUE_FALSE')
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: HrActionChip(
                    label: 'Ajouter une option',
                    icon: Icons.add_outlined,
                    onTap: () => _addOption(index)),
              ),
            const SizedBox(height: 4),
            const Text(
              'Cochez la ou les bonnes réponses.',
              style: TextStyle(fontSize: 9, color: HelmPalette.graphite500),
            ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « envoyer le test » (POST questionnaires/:id/send — miroir
// SendQuestionnaireModal web L547-594).
// ─────────────────────────────────────────────────────────────────────────────
class _SendQuestionnaireSheet extends StatefulWidget {
  const _SendQuestionnaireSheet({
    required this.profiles,
    required this.onSend,
  });

  final List<HrCandidateProfile> profiles;
  final Future<void> Function(String candidateId) onSend;

  @override
  State<_SendQuestionnaireSheet> createState() =>
      _SendQuestionnaireSheetState();
}

class _SendQuestionnaireSheetState extends State<_SendQuestionnaireSheet> {
  final TextEditingController _search = TextEditingController();
  bool _sending = false;
  String? _error;

  List<HrCandidateProfile> get _filtered {
    final String q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return widget.profiles;
    return widget.profiles
        .where((HrCandidateProfile c) =>
            c.fullName.toLowerCase().contains(q) ||
            (c.email ?? '').toLowerCase().contains(q))
        .toList();
  }

  Future<void> _send(HrCandidateProfile c) async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await widget.onSend(c.id);
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _sending = false;
          _error = 'Erreur lors de l\u2019envoi du test.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Envoyer le test à un candidat',
      subtitle: 'Le candidat reçoit un lien de passage par e-mail',
      submitLabel: 'Fermer',
      submitIcon: Icons.close_outlined,
      loading: _sending,
      onSubmit: () => Navigator.of(context).pop(),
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
        HrField(
            label: 'Rechercher', controller: _search, hint: 'Nom ou email…'),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 260),
          child: _filtered.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'Aucun candidat trouvé',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 11, color: HelmPalette.graphite500),
                  ),
                )
              : ListView.separated(
                  shrinkWrap: true,
                  itemCount: _filtered.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (BuildContext context, int index) {
                    final HrCandidateProfile c = _filtered[index];
                    return Material(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      child: InkWell(
                        onTap: _sending ? null : () => _send(c),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: HelmPalette.borderLight),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                c.fullName,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w800,
                                  color: HelmPalette.graphite900,
                                ),
                              ),
                              Text(
                                c.email ?? '—',
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 9.5,
                                    color: HelmPalette.graphite500),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « notation d'une réponse » (GET test-responses/:id + PUT :id/score,
// miroir ScoreResponseModal web L598-659).
// ─────────────────────────────────────────────────────────────────────────────
class _ScoreResponseSheet extends StatefulWidget {
  const _ScoreResponseSheet({
    required this.questionnaire,
    required this.response,
    required this.detail,
    required this.onSubmit,
  });

  final HrQuestionnaire questionnaire;
  final HrQuestionnaireResponse response;
  final Map<String, dynamic> detail;
  final Future<void> Function(num score, String feedback) onSubmit;

  @override
  State<_ScoreResponseSheet> createState() => _ScoreResponseSheetState();
}

class _ScoreResponseSheetState extends State<_ScoreResponseSheet> {
  late final TextEditingController _score = TextEditingController(
      text:
          '${(widget.response.recruiterScore ?? widget.response.autoScorePercent ?? 0).round()}');
  late final TextEditingController _feedback = TextEditingController(
      text: widget.response.recruiterFeedback ?? '');
  bool _loading = false;
  String? _error;

  List<dynamic> get _answers =>
      (widget.detail['responses'] as List<dynamic>?) ?? const <dynamic>[];

  List<dynamic> get _questions =>
      (widget.detail['questionnaireQuestions'] as List<dynamic>?) ??
      const <dynamic>[];

  String _optionAt(List<dynamic>? options, dynamic idx) {
    final int i = idx is int ? idx : (int.tryParse('$idx') ?? -1);
    if (options != null && i >= 0 && i < options.length) {
      return options[i].toString();
    }
    return idx?.toString() ?? '';
  }

  String _answerText(dynamic answer, Map<String, dynamic>? question) {
    final List<dynamic>? options =
        question?['options'] as List<dynamic>?;
    if (answer is List<dynamic>) {
      return answer
          .map((dynamic a) => _optionAt(options, a))
          .where((String s) => s.isNotEmpty)
          .join(', ');
    }
    return _optionAt(options, answer);
  }

  /// Ligne « Q + réponse + correction » du détail (miroir web L616-632).
  Widget _buildAnswerRow(int i) {
    final Map<String, dynamic> answer = _answers[i] is Map<String, dynamic>
        ? _answers[i] as Map<String, dynamic>
        : const <String, dynamic>{};
    final Map<String, dynamic>? question =
        _questions.length > i && _questions[i] is Map<String, dynamic>
            ? _questions[i] as Map<String, dynamic>
            : null;
    final dynamic isCorrect = answer['isCorrect'];
    final String questionText =
        _asString(question?['question']) ?? '—';
    final String answerText = _answerText(answer['answer'], question);
    final String points = _asString(answer['pointsAwarded']) ?? '0';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Q${i + 1}. $questionText',
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: HelmPalette.graphite900,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            'Réponse: $answerText',
            style: const TextStyle(
                fontSize: 10.5, color: HelmPalette.graphite700),
          ),
          if (isCorrect != null)
            Text(
              '${isCorrect == true ? 'Correct' : 'Incorrect'} — $points pt(s)',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: isCorrect == true
                    ? const Color(0xFF16A34A)
                    : HelmPalette.crimson600,
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _submit() async {
    setState(() => _loading = true);
    try {
      await widget.onSubmit(
        int.tryParse(_score.text.trim()) ?? 0,
        _feedback.text.trim(),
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
          _error = 'Erreur lors de l\u2019enregistrement de la note.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final num? auto = widget.response.autoScorePercent;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.88,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Réponses de ${widget.response.candidateName ?? 'candidat'}',
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.navy900,
                          ),
                        ),
                        if (auto != null)
                          Text(
                            'Score automatique : ${auto.round()}%',
                            style: const TextStyle(
                              fontSize: 11,
                              color: HelmPalette.graphite500,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                    color: HelmPalette.graphite500,
                    tooltip: 'Fermer',
                  ),
                ],
              ),
              const Divider(color: HelmPalette.borderLight, height: 20),
              for (int i = 0; i < _answers.length; i++) ...<Widget>[
                _buildAnswerRow(i),
              ],
              if (_answers.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10),
                  child: Text(
                    'Aucune réponse détaillée disponible.',
                    style: TextStyle(
                        fontSize: 10.5, color: HelmPalette.graphite500),
                  ),
                ),
              const Divider(color: HelmPalette.borderLight, height: 20),
              HrField(
                label: 'Note du recruteur (/100)',
                controller: _score,
                keyboardType: TextInputType.number,
                hint: '0-100',
              ),
              HrField(
                label: 'Feedback (optionnel)',
                controller: _feedback,
                maxLines: 3,
                hint: 'Appréciation globale…',
              ),
              const SizedBox(height: 8),
              GradientButton(
                label: 'Enregistrer la note',
                icon: Icons.save_outlined,
                loading: _loading,
                onPressed: _loading ? null : _submit,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile « éligible en préparation » (miroir de la table web L2658-2787) :
// contrat DRAFT/PENDING/ACTIVE + signature recruteur + bouton Embaucher
// désactivé tant que le contrat n'est pas signé employeur.
// ─────────────────────────────────────────────────────────────────────────────
class _EligibleTile extends StatelessWidget {
  const _EligibleTile({
    required this.profile,
    required this.onPrepare,
    required this.onHire,
  });

  final HrCandidateProfile profile;
  final VoidCallback onPrepare;
  final VoidCallback onHire;

  @override
  Widget build(BuildContext context) {
    final HrCandidateApp? app = profile.primaryApp;
    final String contractStatus = app?.contractStatus ?? 'DRAFT';
    final bool signed = app?.isEmployerSigned ?? false;
    final bool directHire = contractStatus == 'ACTIVE';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFDDD6FE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: const Color(0xFFEDE9FE),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.badge_outlined,
                    size: 15, color: Color(0xFF6D28D9)),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Text(
                          profile.fullName,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: HelmPalette.graphite900,
                          ),
                        ),
                        if (directHire)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFDCFCE7),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Text(
                              'EMBAUCHÉ DIRECTEMENT',
                              style: TextStyle(
                                fontSize: 8,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF166534),
                              ),
                            ),
                          ),
                      ],
                    ),
                    Text(
                      'Poste : ${profile.jobTitle ?? 'Aucun poste'}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 9.5, color: HelmPalette.graphite500),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        hrBadge(kContractStatusBadges, contractStatus),
                        _SignatureChip(signed: signed),
                        _ScoreChip(
                            score: profile.finalScore, threshold: _eligThreshold),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              if (!directHire)
                HrActionChip(
                    label: 'Préparer le contrat',
                    icon: Icons.description_outlined,
                    onTap: onPrepare),
              if (!directHire)
                signed
                    ? HrActionChip(
                        label: 'Embaucher',
                        icon: Icons.how_to_reg_outlined,
                        onTap: onHire)
                    : const _DisabledChip(
                        label: 'Embaucher',
                        icon: Icons.warning_amber_outlined,
                        hint: 'Veuillez préparer et signer le contrat d\u2019abord',
                      ),
            ],
          ),
          if (!directHire && !signed)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                'Veuillez préparer et signer le contrat d\u2019abord.',
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFFB45309).withValues(alpha: 0.9),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Seuil d'affichage du score (vert si ≥ 50 — miroir web L2729).
const int _eligThreshold = 50;

/// Pastille signature recruteur (miroir web L2717-2726).
class _SignatureChip extends StatelessWidget {
  const _SignatureChip({required this.signed});

  final bool signed;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: signed ? const Color(0xFFECFDF5) : const Color(0xFFFEF3C7),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            signed ? Icons.check_circle_outline : Icons.schedule_outlined,
            size: 11,
            color: signed ? const Color(0xFF16A34A) : const Color(0xFFB45309),
          ),
          const SizedBox(width: 4),
          Text(
            signed ? 'Signée' : 'En attente',
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              color: signed ? const Color(0xFF16A34A) : const Color(0xFFB45309),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile « prêt à déclarer éligible » (miroir web L2789-2934) : Déclarer
// éligible (score ≥ 50) ou Forcer (score insuffisant).
// ─────────────────────────────────────────────────────────────────────────────
class _ReadyTile extends StatelessWidget {
  const _ReadyTile({
    required this.profile,
    required this.force,
    required this.onDeclare,
  });

  final HrCandidateProfile profile;
  final bool force;
  final VoidCallback onDeclare;

  @override
  Widget build(BuildContext context) {
    final HrCandidateProfile c = profile;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: force ? const Color(0xFFFDE68A) : HelmPalette.borderLight,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: force
                  ? const Color(0xFFFEF3C7)
                  : const Color(0xFFDBEAFE),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              force ? Icons.warning_amber_outlined : Icons.badge_outlined,
              size: 15,
              color: force ? const Color(0xFFB45309) : HelmPalette.navy700,
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  c.fullName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  'Poste : ${c.jobTitle ?? 'Aucun poste'} · Étape : ${c.status == 'ENTRETIEN' ? 'Entretien' : 'Test'}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    _ScoreChip(score: c.finalScore),
                    _RiskChip(risks: c.risks),
                    Text(
                      'Docs: ${c.primaryApp?.score.toInt() ?? 0}%'
                      '${c.interviewScore != null ? ' · Entretien: ${c.interviewScore}%' : ''}'
                      '${c.testScore != null ? ' · Test: ${c.testScore}%' : ''}',
                      style: const TextStyle(
                          fontSize: 9, color: HelmPalette.graphite500),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                HrActionChip(
                  label: force ? 'Forcer' : 'Déclarer éligible',
                  icon: force
                      ? Icons.warning_amber_outlined
                      : Icons.verified_outlined,
                  danger: force,
                  onTap: onDeclare,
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
// Tuile « embauché » (miroir web L2937-3010) : score final + relance email
// de signature si le candidat n'a pas encore signé.
// ─────────────────────────────────────────────────────────────────────────────
class _HiredTile extends StatelessWidget {
  const _HiredTile({required this.profile, required this.onResend});

  final HrCandidateProfile profile;
  final VoidCallback onResend;

  @override
  Widget build(BuildContext context) {
    final HrCandidateProfile c = profile;
    final HrCandidateApp? app = c.primaryApp;
    final bool employeeSigned = app?.isEmployeeSigned ?? false;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: HelmPalette.borderLight),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: const Color(0xFFDCFCE7),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.how_to_reg_outlined,
                size: 15, color: Color(0xFF166534)),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  c.fullName,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
                Text(
                  'Poste : ${c.jobTitle ?? 'Aucun poste'} · ${hrDate(c.createdAt)}',
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 9.5, color: HelmPalette.graphite500),
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    _ScoreChip(score: c.finalScore),
                    const HrStatusBadge(
                        label: 'Recruté',
                        bg: Color(0xFFDCFCE7),
                        fg: Color(0xFF166534)),
                  ],
                ),
                if ((c.scoreBreakdown ?? '').isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      c.scoreBreakdown!,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 9, color: HelmPalette.graphite500),
                    ),
                  ),
                if ((app?.contractId ?? '').isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  employeeSigned
                      ? const _SignatureChip(signed: true)
                      : HrActionChip(
                          label: 'Relancer',
                          icon: Icons.refresh_outlined,
                          onTap: onResend),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « confirmation d'embauche » (miroir du modal web L3013-3118) :
// récapitulatif + effet de l'action (activation staff, email, identifiants).
// ─────────────────────────────────────────────────────────────────────────────
class _HireConfirmSheet extends StatelessWidget {
  const _HireConfirmSheet({required this.profile, required this.onSubmit});

  final HrCandidateProfile profile;
  final Future<void> Function() onSubmit;

  @override
  Widget build(BuildContext context) {
    final HrCandidateProfile c = profile;
    return HrSheetShell(
      title: 'Confirmer l\u2019embauche',
      subtitle:
          'Le contrat a été signé par le recruteur — active le personnel et envoie l\u2019email d\u2019embauche',
      submitLabel: 'Confirmer l\u2019embauche',
      submitIcon: Icons.how_to_reg_outlined,
      onSubmit: onSubmit,
      children: <Widget>[
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: HelmPalette.borderLight),
          ),
          child: Column(
            children: <Widget>[
              HrInfoRow(label: 'Candidat', value: c.fullName),
              HrInfoRow(label: 'Poste', value: c.jobTitle ?? '—'),
              HrInfoRow(label: 'Score final', value: '${c.finalScore}%'),
              const HrInfoRow(
                  label: 'Contrat', value: 'Signé par le recruteur'),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: const Color(0xFFEFF6FF),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: HelmPalette.navy700.withValues(alpha: 0.2)),
          ),
          child: const Text(
            'En confirmant, le système va : 1) activer la fiche Personnel '
            '(PENDING_HIRE → ACTIVE), 2) passer le contrat en attente de '
            'signature du candidat, 3) générer un lien de signature et envoyer '
            'l\u2019email d\u2019embauche, 4) créer automatiquement ses '
            'identifiants de connexion.',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: HelmPalette.navy700,
              height: 1.45,
            ),
          ),
        ),
        if (c.finalScore < 50) ...<Widget>[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: const Text(
              'Score final insuffisant : l\u2019embauche n\u2019est pas '
              'recommandée (score inférieur au seuil de 50%).',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: Color(0xFF92400E),
                height: 1.4,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « création de contrat » (POST /hr/contracts — CreateContractDto) :
// fallback quand aucun contrat DRAFT n'existe pour un staff éligible.
// ─────────────────────────────────────────────────────────────────────────────
class _ContractCreateSheet extends StatefulWidget {
  const _ContractCreateSheet({
    required this.staffId,
    required this.candidateName,
    required this.onSubmit,
  });

  final String staffId;
  final String candidateName;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_ContractCreateSheet> createState() => _ContractCreateSheetState();
}

class _ContractCreateSheetState extends State<_ContractCreateSheet> {
  String _contractType = 'CDI';
  String _statutContractuel = 'SALARIE_DECLARE';
  late final TextEditingController _startDate = TextEditingController(
      text: DateTime.now().toIso8601String().substring(0, 10));
  final TextEditingController _baseSalary = TextEditingController();
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    final num salary =
        num.tryParse(_baseSalary.text.trim().replaceAll(' ', '')) ?? 0;
    if (salary <= 0) {
      setState(() => _error = 'Indiquez le salaire de base (montant > 0).');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(<String, dynamic>{
        'staffId': widget.staffId,
        'contractType': _contractType,
        'statutContractuel': _statutContractuel,
        'startDate': _startDate.text.trim(),
        'baseSalary': salary,
      });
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
          _error = 'Erreur lors de la création du contrat.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool prestataire = _statutContractuel == 'PRESTATAIRE_SERVICE';
    return HrSheetShell(
      title: 'Préparer le contrat',
      subtitle: '${widget.candidateName} — contrat de travail (DRAFT)',
      submitLabel: 'Créer le contrat',
      submitIcon: Icons.description_outlined,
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
          label: 'Statut contractuel',
          value: _statutContractuel,
          options: const <(String, String)>[
            ('SALARIE_DECLARE', 'Salarié déclaré (CNSS)'),
            ('SALARIE_NON_DECLARE', 'Salarié non déclaré'),
            ('PRESTATAIRE_SERVICE', 'Prestataire de services'),
          ],
          onChanged: (String? v) {
            final String statut = v ?? 'SALARIE_DECLARE';
            setState(() {
              _statutContractuel = statut;
              _contractType = statut == 'PRESTATAIRE_SERVICE'
                  ? 'PRESTATION'
                  : (_contractType == 'PRESTATION' ? 'CDI' : _contractType);
            });
          },
        ),
        HrSelectField(
          label: 'Type de contrat',
          value: prestataire ? 'PRESTATION' : _contractType,
          options: prestataire
              ? const <(String, String)>[('PRESTATION', 'Prestation de services')]
              : const <(String, String)>[
                  ('CDI', 'CDI'),
                  ('CDD', 'CDD'),
                ],
          // Bloqué en mode prestataire (miroir du select désactivé web).
          onChanged: prestataire
              ? (_) {}
              : (String? v) => setState(() => _contractType = v ?? 'CDI'),
        ),
        HrDateField(label: 'Date de début', controller: _startDate),
        HrField(
          label: 'Salaire de base (FCFA)',
          controller: _baseSalary,
          keyboardType: TextInputType.number,
          hint: 'Ex : 250000',
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Tuile « base de talents » (miroir web L3136-3169).
// ─────────────────────────────────────────────────────────────────────────────
class _TalentTile extends StatelessWidget {
  const _TalentTile({required this.entry, required this.onRemove});

  final HrTalentPoolEntry entry;
  final VoidCallback onRemove;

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
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.star_outline,
                size: 15, color: Color(0xFFB45309)),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      entry.name ?? 'Profil',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: HelmPalette.graphite900,
                      ),
                    ),
                    if ((entry.category ?? '').isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          entry.category!,
                          style: const TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFB45309),
                          ),
                        ),
                      ),
                  ],
                ),
                if ((entry.email ?? '').isNotEmpty)
                  Text(
                    'Email : ${entry.email}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 9.5, color: HelmPalette.graphite500),
                  ),
                if ((entry.phone ?? '').isNotEmpty)
                  Text(
                    'Tél : ${entry.phone}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 9.5, color: HelmPalette.graphite500),
                  ),
                Text(
                  'Statut : ${entry.status ?? '—'}',
                  style: const TextStyle(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.navy700,
                  ),
                ),
                const SizedBox(height: 6),
                HrActionChip(
                    label: 'Retirer',
                    icon: Icons.delete_outline,
                    danger: true,
                    onTap: onRemove),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Feuille « ajouter à la base de talents » (POST talent-pool/:candidateId,
// miroir du modal web L3171-3203).
// ─────────────────────────────────────────────────────────────────────────────
class _TalentAddSheet extends StatefulWidget {
  const _TalentAddSheet({
    required this.profiles,
    required this.onSubmit,
  });

  final List<HrCandidateProfile> profiles;
  final Future<void> Function(String candidateId, String category, String status)
      onSubmit;

  @override
  State<_TalentAddSheet> createState() => _TalentAddSheetState();
}

class _TalentAddSheetState extends State<_TalentAddSheet> {
  String? _candidateId;
  final TextEditingController _category =
      TextEditingController(text: 'Développement');
  final TextEditingController _status = TextEditingController(text: 'Disponible');
  bool _loading = false;
  String? _error;

  Future<void> _submit() async {
    if (_candidateId == null || _candidateId!.isEmpty) {
      setState(() => _error = 'Sélectionnez le candidat.');
      return;
    }
    if (_category.text.trim().isEmpty) {
      setState(() => _error = 'Indiquez la catégorie technique/métier.');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.onSubmit(
        _candidateId!,
        _category.text.trim(),
        _status.text.trim(),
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
          _error = 'Erreur lors de l\u2019ajout à la base de talents.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return HrSheetShell(
      title: 'Ajouter un candidat à la base de talents',
      subtitle: 'Conservez les profils prometteurs pour de futures offres',
      submitLabel: 'Ajouter',
      submitIcon: Icons.star_outline,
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
          label: 'Candidat',
          value: _candidateId,
          options: <(String, String)>[
            for (final HrCandidateProfile c in widget.profiles)
              (c.id, c.fullName.isEmpty ? 'Candidat' : c.fullName),
          ],
          onChanged: (String? v) => setState(() => _candidateId = v),
        ),
        HrField(
          label: 'Catégorie technique/métier',
          controller: _category,
          hint: 'Ex : Informatique, Admin',
        ),
        HrField(
          label: 'Statut du profil',
          controller: _status,
          hint: 'Ex : Disponible, En poste',
        ),
      ],
    );
  }
}
