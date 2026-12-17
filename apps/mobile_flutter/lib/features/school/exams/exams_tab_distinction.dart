import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/theme/helm_palette.dart';
import '../../../shared/widgets/helm_widgets.dart';
import 'exams_promo_repository.dart';
import 'exams_repository.dart';
import 'exams_scope.dart';
import 'exams_shared.dart';

// ═══════════════════════════════════════════════════════════════════════════
// Module Examens — Onglet « Distinction » (certificats réels).
// Miroir EXACT du DistinctionWorkspace web :
//   • GET /exams/promotion/class/:classId — moyennes (/20) ;
//     piste anglophone détectée (évaluations VALIDATED de codes FCA/SCA
//     — First CA / Second CA — ou classe language=EN) → base 100 avec
//     conversion average × 5 (identique au web) ; maternelle → base 3.
//   • Mentions calculées CÔTÉ CLIENT (seuils web exacts) :
//       MATERNELLE ≥90 Étoile d'Or · ≥75 Étoile d'Argent · ≥60 Étoile de
//       Bronze · sinon Petit Explorateur ; SECONDAIRE ≥80 Félicitations ·
//       ≥70 Encouragements · ≥60 Honneur ; PRIMAIRE idem + ≥50 Courage.
//   • rank = rang par moyenne décroissante.
//   • POST /institutional-exams/distinctions/generate-certificate → PDF
//     individuel partagé ; /send-certificate → email parent + Helm Connect
//     + notification cloche ; /generate-board → tableau d'honneur collectif.
//   • « Envoyer tous les certificats » : boucle séquentielle avec compteur
//     de progression (web handleSendAll).
// ═══════════════════════════════════════════════════════════════════════════

class _DistinctionStudent {
  final String id;
  final String name;
  final String matricule;
  final num? average;
  final int base;
  final String? distinctionLabel;
  final String? distinctionCode;
  int? rank;

  _DistinctionStudent({
    required this.id,
    required this.name,
    required this.matricule,
    required this.average,
    required this.base,
    this.distinctionLabel,
    this.distinctionCode,
    this.rank,
  });

  bool get awarded => distinctionCode != null;
}

class ExamsDistinctionTab extends ConsumerStatefulWidget {
  const ExamsDistinctionTab({super.key});

  @override
  ConsumerState<ExamsDistinctionTab> createState() => _ExamsDistinctionTabState();
}

class _ExamsDistinctionTabState extends ConsumerState<ExamsDistinctionTab> {
  ExamsRepository? _repo;
  ExamsPromoRepository? _promo;

  bool _loading = true;
  List<Map<String, dynamic>> _classes = const <Map<String, dynamic>>[];
  List<ExamPeriod> _periods = const <ExamPeriod>[];
  String? _classId;
  String? _periodId;

  bool _isEn = false;
  List<_DistinctionStudent> _students = const <_DistinctionStudent>[];

  bool _generatingBoard = false;
  final Set<String> _certBusy = <String>{};
  final Set<String> _sendBusy = <String>{};
  bool _sendingAll = false;
  int _sendProgress = 0;
  int _sendTotal = 0;

  @override
  void initState() {
    super.initState();
    ref.listenManual<ExamScopeState>(examScopeProvider, (ExamScopeState? prev, ExamScopeState next) {
      if (prev?.scope?.levelId != next.scope?.levelId) _load();
    });
    _load();
  }

  Map<String, dynamic>? get _selectedClass {
    for (final Map<String, dynamic> c in _classes) {
      if ('${c['id']}' == _classId) return c;
    }
    return null;
  }

  String get _selectedClassName => '${_selectedClass?['name'] ?? ''}';

  /// Niveau scolaire de la classe (repli PRIMAIRE — défaut web).
  String get _level =>
      promoLevelOf(_selectedClass ?? const <String, dynamic>{});

  List<_DistinctionStudent> get _awarded =>
      _students.where((_DistinctionStudent s) => s.awarded).toList();

  // ── Chargement ─────────────────────────────────────────────────────────────

  Future<void> _load() async {
    setState(() => _loading = true);
    final String? year = examsAcademicYearId(ref);
    if (year == null || year.isEmpty) {
      setState(() => _loading = false);
      return;
    }
    _repo ??= ExamsRepository(ref.read(apiClientProvider).dio);
    _promo ??= ExamsPromoRepository(ref.read(apiClientProvider).dio);
    // ⭐ 2026-12-16 (PARITÉ WEB) — schoolLevelId explicite : sans lui, un
    //    compte restreint multi-niveaux (secrétaire) recevait 400 avalée →
    //    faux « aucune classe ».
    final ExamScope? scope = examScopeOf(ref);
    final List<dynamic> res = await Future.wait(<Future<dynamic>>[
      _repo!.classes(year, schoolLevelId: scope?.levelId),
      _repo!.periods(year),
    ]);
    if (!mounted) return;
    setState(() {
      _classes = res[0] as List<Map<String, dynamic>>;
      // ⭐ Isolation stricte niveau + piste (miroir filterClassesForLevel web).
      final ExamScope? scope = examScopeOf(ref);
      final List<Map<String, dynamic>> levelClasses =
          filterClassesForLevel(_classes, scope?.levelId, scope?.language);
      sortClassesPedagogically(levelClasses, isEN: scope?.isEN ?? false);
      _classes = levelClasses;
      _periods = res[1] as List<ExamPeriod>;
      if (_classId == null && _classes.isNotEmpty) _classId = '${_classes.first['id']}';
      if (_periodId == null && _periods.isNotEmpty) _periodId = _periods.first.id;
    });
    await _loadStudents();
  }

  Future<void> _loadStudents() async {
    final String? year = examsAcademicYearId(ref);
    if (year == null || year.isEmpty || _classId == null || _periodId == null) {
      if (mounted) {
        setState(() {
          _students = const <_DistinctionStudent>[];
          _loading = false;
        });
      }
      return;
    }
    setState(() => _loading = true);
    // ⭐ FIX FUITE 2026-12-15 — isolation par piste (FR/EN) : moyennes ET
    //    évaluations scopées sur la piste du niveau actif (miroir web
    //    DistinctionWorkspace : language: scopeLang sur les deux appels).
    final ExamScope? scope = examScopeOf(ref);
    final List<dynamic> res = await Future.wait(<Future<dynamic>>[
      _promo!.promotionStudents(_classId!, year, language: scope?.language),
      _repo!.evaluations(year,
          classId: _classId,
          status: 'VALIDATED',
          language: scope?.language),
    ]);
    if (!mounted) return;
    final List<Map<String, dynamic>> rows =
        res[0] as List<Map<String, dynamic>>;
    final List<ExamEvaluation> validated = res[1] as List<ExamEvaluation>;

    // ── Détection de la piste anglophone (web : scopeLang === 'EN') ──
    // Évaluations VALIDATED de type First CA / Second CA (codes FCA / SCA,
    // variantes FIRST_CA / SECOND_CA) ou champ language=EN de la classe.
    bool isEn = promoLanguageOf(_selectedClass ?? const <String, dynamic>{}) == 'EN';
    if (!isEn) {
      for (final ExamEvaluation e in validated) {
        final String code = (e.evaluationTypeCode ?? '').toUpperCase();
        if (code == 'FCA' || code == 'SCA' || code == 'FIRST_CA' || code == 'SECOND_CA') {
          isEn = true;
          break;
        }
      }
    }

    // ── Base de notation (web exact) : 3 maternelle, 100 piste EN, 20 sinon ──
    final bool isMaternelle = _level == 'MATERNELLE';
    final bool isSecondaire = _level == 'SECONDAIRE';
    final int base = isMaternelle ? 3 : (isEn ? 100 : 20);

    final List<_DistinctionStudent> list = <_DistinctionStudent>[];
    for (final Map<String, dynamic> s in rows) {
      final num? raw = promoNumOf(s['generalAverage']);
      // Conversion /20 → /100 pour la piste anglophone (web : rawAvg * 5).
      final num? avg =
          (isEn && !isMaternelle && raw != null) ? raw * 5 : raw;
      final ({String label, String code})? mention = avg == null
          ? null
          : _mentionOf(avg, base,
              isMaternelle: isMaternelle, isSecondaire: isSecondaire, isEn: isEn);
      list.add(_DistinctionStudent(
        id: '${s['id'] ?? ''}',
        name: '${s['name'] ?? 'Élève'}',
        matricule: '${s['matricule'] ?? ''}',
        average: avg,
        base: base,
        distinctionLabel: mention?.label,
        distinctionCode: mention?.code,
      ));
    }

    // Rang par moyenne décroissante (web : sort desc puis rank = i + 1).
    final List<_DistinctionStudent> sorted = List<_DistinctionStudent>.from(list)
      ..sort((_DistinctionStudent a, _DistinctionStudent b) {
        final num av = a.average ?? -1;
        final num bv = b.average ?? -1;
        return bv.compareTo(av);
      });
    for (int i = 0; i < sorted.length; i++) {
      sorted[i].rank = i + 1;
    }
    setState(() {
      _isEn = isEn;
      _students = sorted;
      _loading = false;
    });
  }

  /// Mentions — seuils EXACTS du DistinctionWorkspace web (lignes 150-190).
  ({String label, String code})? _mentionOf(
    num avg,
    int base, {
    required bool isMaternelle,
    required bool isSecondaire,
    required bool isEn,
  }) {
    final num pct = (avg / base) * 100;
    if (isMaternelle) {
      if (pct >= 90) return (label: isEn ? 'Gold Star' : 'Étoile d\u2019Or', code: 'MAT_OR');
      if (pct >= 75) return (label: isEn ? 'Silver Star' : 'Étoile d\u2019Argent', code: 'MAT_ARGENT');
      if (pct >= 60) return (label: isEn ? 'Bronze Star' : 'Étoile de Bronze', code: 'MAT_BRONZE');
      return (label: isEn ? 'Little Explorer' : 'Petit Explorateur', code: 'MAT_EXPLO');
    }
    if (isSecondaire) {
      if (pct >= 80) return (label: isEn ? 'Congratulations' : 'Félicitations', code: 'SEC_FELIC');
      if (pct >= 70) return (label: isEn ? 'Encouragements' : 'Encouragements', code: 'SEC_ENCOU');
      if (pct >= 60) return (label: isEn ? 'Honour' : 'Honneur', code: 'SEC_HONNEUR');
      return null;
    }
    // PRIMAIRE (et tout niveau non identifié) — repli web `scopeLevel || 'PRIMAIRE'`.
    if (pct >= 80) return (label: isEn ? 'Congratulations' : 'Félicitations', code: 'PRI_FELIC');
    if (pct >= 70) return (label: isEn ? 'Encouragements' : 'Encouragements', code: 'PRI_ENCOU');
    if (pct >= 60) return (label: isEn ? 'Honour' : 'Honneur', code: 'PRI_HONNEUR');
    if (pct >= 50) return (label: isEn ? 'Endeavour' : 'Courage', code: 'PRI_COURAGE');
    return null;
  }

  // ── Payloads (copies EXACTES du web) ───────────────────────────────────────

  Map<String, dynamic> _certBody(_DistinctionStudent s, {required bool withLabel}) {
    final String? year = examsAcademicYearId(ref);
    return <String, dynamic>{
      'studentId': s.id,
      'studentName': s.name,
      'classId': _classId,
      'className': _selectedClassName,
      'periodId': _periodId,
      'academicYearId': year,
      'level': _level,
      'code': s.distinctionCode,
      'average': s.average,
      'base': s.base,
      'rank': s.rank,
      'classSize': _students.length,
      if (withLabel) 'distinctionLabel': s.distinctionLabel,
      'language': _isEn ? 'EN' : 'FR',
    };
  }

  // ── Certificat individuel (PDF partagé) ────────────────────────────────────

  Future<void> _generateCertificate(_DistinctionStudent s) async {
    if (!s.awarded || _certBusy.contains(s.id)) return;
    setState(() => _certBusy.add(s.id));
    final Uint8List? bytes =
        await _promo!.distinctionCertificatePdf(_certBody(s, withLabel: false));
    if (!mounted) return;
    setState(() => _certBusy.remove(s.id));
    if (bytes == null || bytes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Génération du certificat impossible — vérifiez la connexion puis réessayez.'),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    try {
      final Directory dir = await getTemporaryDirectory();
      final String safeName = promoSafeFileName(s.name);
      final File file = File('${dir.path}/certificat_$safeName.pdf');
      await file.writeAsBytes(bytes, flush: true);
      await Share.shareXFiles(<XFile>[XFile(file.path)],
          text: 'Certificat de ${s.name} — Academia Helm');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Certificat de ${s.name} généré.'),
          backgroundColor: HelmPalette.emeraldDeep,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Impossible de préparer le fichier : $e'),
          backgroundColor: HelmPalette.crimson500,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  // ── Envoi d'un certificat (email + Helm Connect + cloche) ──────────────────

  Future<void> _sendCertificate(_DistinctionStudent s) async {
    if (!s.awarded || _sendBusy.contains(s.id)) return;
    setState(() => _sendBusy.add(s.id));
    final Map<String, dynamic>? res =
        await _promo!.sendDistinctionCertificate(_certBody(s, withLabel: true));
    if (!mounted) return;
    setState(() => _sendBusy.remove(s.id));
    if (res == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Erreur envoi : le certificat n\u2019a pas pu être transmis.'),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    await _showSendResult(s, _sendResultLines(res));
  }

  /// Composition du résultat — identique à l'alerte web (handleSendCertificate).
  List<String> _sendResultLines(Map<String, dynamic> res) {
    final Map<String, dynamic> results = res['results'] is Map<String, dynamic>
        ? res['results'] as Map<String, dynamic>
        : const <String, dynamic>{};
    final List<String> parts = <String>[];
    final String email = '${results['email'] ?? ''}';
    if (email == 'sent') {
      parts.add('✅ Email envoyé');
    } else if (email.isNotEmpty) {
      parts.add('❌ Email : $email');
    } else {
      parts.add('⚠️ Pas d\u2019email parent');
    }
    final String hc = '${results['helmConnect'] ?? ''}';
    if (hc == 'sent') {
      parts.add('✅ Helm Connect');
    } else if (hc.isNotEmpty) {
      parts.add('❌ Helm Connect : $hc');
    }
    final String bell = '${results['bellIcon'] ?? ''}';
    if (bell == 'sent') {
      parts.add('✅ Notification parent');
    } else if (bell.isNotEmpty) {
      parts.add('❌ Notification : $bell');
    }
    return parts;
  }

  Future<void> _showSendResult(_DistinctionStudent s, List<String> lines) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
            20, 20, 20, 20 + MediaQuery.of(ctx).padding.bottom * 0.5),
        // ⭐ P1 — la liste des résultats d'envoi peut s'allonger : hauteur
        //    plafonnée + scroll pour garder « Terminer » accessible.
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.86,
          ),
          child: SingleChildScrollView(
            child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Certificat de ${s.name} envoyé !',
              style: const TextStyle(
                  fontSize: 14.5, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
            ),
            const SizedBox(height: 12),
            for (final String line in lines)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  line,
                  style: const TextStyle(
                      fontSize: 12.5, color: HelmPalette.graphite700, height: 1.4),
                ),
              ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: GradientButton(
                label: 'Terminer',
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ),
          ],
        ),
            ),
          ),
        ),
    );
  }

  // ── Envoi global (boucle séquentielle, web handleSendAll) ──────────────────

  Future<void> _sendAll() async {
    final List<_DistinctionStudent> awarded = _awarded;
    if (awarded.isEmpty || _sendingAll) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Envoyer tous les certificats',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
        ),
        content: Text(
          'Envoyer ${awarded.length} certificat(s) par email aux parents '
          '(email, Helm Connect et notification parent) ?',
          style: const TextStyle(fontSize: 12.5, color: HelmPalette.graphite700, height: 1.45),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Annuler', style: TextStyle(color: HelmPalette.graphite700)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Envoyer',
                style: TextStyle(
                    color: HelmPalette.navySite, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() {
      _sendingAll = true;
      _sendProgress = 0;
      _sendTotal = awarded.length;
    });
    int sent = 0;
    int failed = 0;
    for (final _DistinctionStudent s in awarded) {
      final Map<String, dynamic>? res =
          await _promo!.sendDistinctionCertificate(_certBody(s, withLabel: true));
      if (res != null) {
        sent++;
      } else {
        failed++;
      }
      if (mounted) setState(() => _sendProgress++);
    }
    if (!mounted) return;
    setState(() => _sendingAll = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(
          'Envoi terminé : $sent certificat(s) transmis, $failed échec(s).'),
      backgroundColor: failed == 0 ? HelmPalette.emeraldDeep : HelmPalette.amber,
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 5),
    ));
    await _showSendAllResult(sent, failed);
  }

  Future<void> _showSendAllResult(int sent, int failed) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
            20, 20, 20, 20 + MediaQuery.of(ctx).padding.bottom * 0.5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
              'Envoi terminé',
              style: TextStyle(
                  fontSize: 15, fontWeight: FontWeight.w800, color: HelmPalette.navy900),
            ),
            const SizedBox(height: 12),
            _summaryLine('Certificats envoyés', '$sent',
                failed == 0 ? HelmPalette.emeraldDeep : HelmPalette.graphite900),
            _summaryLine('Échecs', '$failed',
                failed > 0 ? HelmPalette.crimson500 : HelmPalette.graphite900),
            _summaryLine('Destinataires', 'Parents des élèves distinctés',
                HelmPalette.graphite700),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: GradientButton(
                label: 'Terminer',
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _summaryLine(String label, String value, Color valueColor) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Text(label,
              style: const TextStyle(fontSize: 12.5, color: HelmPalette.graphite700)),
          Text(value,
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: valueColor)),
        ],
      ),
    );
  }

  // ── Tableau d'honneur collectif (PDF) ──────────────────────────────────────

  Future<void> _generateBoard() async {
    if (_classId == null || _periodId == null || _generatingBoard) return;
    setState(() => _generatingBoard = true);
    final String? year = examsAcademicYearId(ref);
    final Map<String, dynamic> body = <String, dynamic>{
      'classId': _classId,
      'periodId': _periodId,
      'academicYearId': year,
      'level': _level,
      'language': _isEn ? 'EN' : 'FR',
    };
    final Uint8List? bytes = await _promo!.distinctionBoardPdf(body);
    if (!mounted) return;
    setState(() => _generatingBoard = false);
    if (bytes == null || bytes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(
            'Génération impossible — il faut des moyennes VALIDATED pour cette classe et période.'),
        backgroundColor: HelmPalette.crimson500,
        behavior: SnackBarBehavior.floating,
      ));
      return;
    }
    try {
      final Directory dir = await getTemporaryDirectory();
      final String safeClass = promoSafeFileName(_selectedClassName);
      final File file = File('${dir.path}/tableau_honneur_$safeClass.pdf');
      await file.writeAsBytes(bytes, flush: true);
      await Share.shareXFiles(<XFile>[XFile(file.path)],
          text: 'Tableau d\u2019honneur — ${_selectedClassName} — Academia Helm');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Tableau d\u2019honneur généré — enregistré dans Téléchargements.'),
          backgroundColor: HelmPalette.emeraldDeep,
          behavior: SnackBarBehavior.floating,
        ));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Impossible de préparer le fichier : $e'),
          backgroundColor: HelmPalette.crimson500,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  // ── KPIs ───────────────────────────────────────────────────────────────────

  Map<String, int> get _mentionCounts {
    final Map<String, int> counts = <String, int>{};
    for (final _DistinctionStudent s in _students) {
      if (s.distinctionCode == null) continue;
      counts[s.distinctionCode!] = (counts[s.distinctionCode!] ?? 0) + 1;
    }
    return counts;
  }

  // ── UI ─────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        children: const <Widget>[
          ShimmerBox(width: double.infinity, height: 44, radius: 14),
          SizedBox(height: 12),
          ShimmerBox(width: double.infinity, height: 160, radius: 16),
        ],
      );
    }
    final Map<String, int> counts = _mentionCounts;
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Column(
            children: <Widget>[
              FilterRow(
                label: 'Classe',
                options: _classes,
                selectedId: _classId,
                idOf: (dynamic c) => '${(c as Map<String, dynamic>)['id']}',
                labelOf: (dynamic c) => '${(c as Map<String, dynamic>)['name'] ?? 'Classe'}',
                onSelect: (String id) {
                  setState(() {
                    _classId = id;
                    _students = const <_DistinctionStudent>[];
                  });
                  _loadStudents();
                },
              ),
              const SizedBox(height: 8),
              FilterRow(
                label: 'Période',
                options: _periods,
                selectedId: _periodId,
                idOf: (dynamic p) => (p as ExamPeriod).id,
                labelOf: (dynamic p) => (p as ExamPeriod).name,
                onSelect: (String id) {
                  setState(() {
                    _periodId = id;
                    _students = const <_DistinctionStudent>[];
                  });
                  _loadStudents();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: <Widget>[
              // ── KPIs : total élèves + distinctions par mention ──
              Row(
                children: <Widget>[
                  Expanded(
                    child: StatCard(
                      label: 'Élèves',
                      value: '${_students.length}',
                      icon: Icons.groups,
                      bg: const Color(0xFFEFF6FF),
                      fg: HelmPalette.navy700,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: StatCard(
                      label: 'Distinctions',
                      value: '${_awarded.length}',
                      icon: Icons.emoji_events_outlined,
                      bg: const Color(0xFFFFFBEB),
                      fg: HelmPalette.gold600,
                    ),
                  ),
                ],
              ),
              if (counts.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    for (final MapEntry<String, int> e in counts.entries)
                      _MentionStat(code: e.key, label: _mentionLabel(e.key), count: e.value),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              GradientButton(
                label: 'Tableau d\u2019honneur (PDF)',
                icon: Icons.emoji_events,
                loading: _generatingBoard,
                onPressed: _generatingBoard ? null : _generateBoard,
              ),
              const SizedBox(height: 8),
              GradientButton(
                label: _sendingAll
                    ? 'Envoi $_sendProgress/$_sendTotal…'
                    : 'Envoyer tous les certificats',
                icon: Icons.send_outlined,
                loading: _sendingAll,
                onPressed: (_sendingAll || _awarded.isEmpty) ? null : _sendAll,
              ),
              const SizedBox(height: 16),
              SectionHeader(
                  title: 'Élèves & mentions${_isEn ? ' — piste anglophone (base /100)' : ''}'),
              if (_students.isEmpty)
                const EmptyState(
                  message:
                      'Aucune moyenne disponible pour cette classe et cette période — '
                      'les moyennes alimentent le calcul des mentions.',
                  icon: Icons.emoji_events_outlined,
                )
              else
                LayoutBuilder(
                  builder: (BuildContext context, BoxConstraints c) {
                    if (c.maxWidth >= 600) {
                      return GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          mainAxisExtent: 148,
                        ),
                        itemCount: _students.length,
                        itemBuilder: (BuildContext context, int i) =>
                            _StudentDistCard(
                          s: _students[i],
                          certBusy: _certBusy.contains(_students[i].id),
                          sendBusy: _sendBusy.contains(_students[i].id),
                          onCertificate: _generateCertificate,
                          onSend: _sendCertificate,
                        ),
                      );
                    }
                    return Column(
                      children: <Widget>[
                        for (final _DistinctionStudent s in _students) ...<Widget>[
                          _StudentDistCard(
                            s: s,
                            certBusy: _certBusy.contains(s.id),
                            sendBusy: _sendBusy.contains(s.id),
                            onCertificate: _generateCertificate,
                            onSend: _sendCertificate,
                          ),
                          const SizedBox(height: 10),
                        ],
                      ],
                    );
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }

  String _mentionLabel(String code) {
    for (final _DistinctionStudent s in _students) {
      if (s.distinctionCode == code && s.distinctionLabel != null) {
        return s.distinctionLabel!;
      }
    }
    return code;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Couleurs de mention — pastilles existantes du design system.
// ─────────────────────────────────────────────────────────────────────────────
({Color bg, Color fg}) _mentionColors(String code) {
  switch (code) {
    case 'MAT_OR':
      return (bg: const Color(0xFFFFFBEB), fg: HelmPalette.gold600);
    case 'MAT_ARGENT':
      return (bg: HelmPalette.mist, fg: HelmPalette.graphite700);
    case 'MAT_BRONZE':
      return (bg: const Color(0xFFFEF3C7), fg: const Color(0xFF92400E));
    case 'MAT_EXPLO':
      return (bg: const Color(0xFFDCFCE7), fg: const Color(0xFF166534));
    case 'SEC_FELIC':
    case 'PRI_FELIC':
      return (bg: const Color(0xFFDCFCE7), fg: const Color(0xFF166534));
    case 'SEC_ENCOU':
    case 'PRI_ENCOU':
      return (bg: const Color(0xFFEFF6FF), fg: HelmPalette.navy700);
    case 'SEC_HONNEUR':
    case 'PRI_HONNEUR':
      return (bg: const Color(0xFFE0E7FF), fg: const Color(0xFF3730A3));
    case 'PRI_COURAGE':
      return (bg: const Color(0xFFFEF3C7), fg: const Color(0xFF92400E));
    default:
      return (bg: const Color(0xFFF1F5F9), fg: const Color(0xFF475569));
  }
}

/// Pastille KPI « mention × count ».
class _MentionStat extends StatelessWidget {
  const _MentionStat({required this.code, required this.label, required this.count});

  final String code;
  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final ({Color bg, Color fg}) c = _mentionColors(code);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: c.bg,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: c.fg.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            '$count ×',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: c.fg),
          ),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: c.fg),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Carte élève distinctée — rang, moyenne (/base), badge mention coloré,
// boutons « Certificat » (PDF partagé) et « Envoyer » (email + Helm Connect).
// Les élèves sans note affichent « — » et n'ont pas de bouton certificat.
// ─────────────────────────────────────────────────────────────────────────────
class _StudentDistCard extends StatelessWidget {
  const _StudentDistCard({
    required this.s,
    required this.certBusy,
    required this.sendBusy,
    required this.onCertificate,
    required this.onSend,
  });

  final _DistinctionStudent s;
  final bool certBusy;
  final bool sendBusy;
  final void Function(_DistinctionStudent) onCertificate;
  final void Function(_DistinctionStudent) onSend;

  @override
  Widget build(BuildContext context) {
    final num? avg = s.average;
    final String avgLabel = avg == null
        ? '—'
        : '${avg % 1 == 0 ? avg.toInt().toString() : avg.toStringAsFixed(1)}'
            '/${s.base}';
    final bool first = s.rank == 1 && s.awarded;
    final ({Color bg, Color fg}) mention =
        s.distinctionCode == null ? _mentionColors('') : _mentionColors(s.distinctionCode!);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: first ? const Color(0xFFFFFBEB) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: first
              ? HelmPalette.gold600.withValues(alpha: 0.45)
              : HelmPalette.navySite.withValues(alpha: 0.10),
        ),
        boxShadow: HelmPalette.cardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: first ? HelmPalette.gold600.withValues(alpha: 0.15) : HelmPalette.mist,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  first ? '🥇' : '#${s.rank ?? '—'}',
                  style: TextStyle(
                    fontSize: first ? 12 : 10,
                    fontWeight: FontWeight.w900,
                    color: HelmPalette.graphite700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  s.name,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: HelmPalette.graphite900,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                avgLabel,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w900,
                  color: avg == null ? HelmPalette.graphite500 : HelmPalette.navySite,
                ),
              ),
            ],
          ),
          if (s.matricule.isNotEmpty && s.matricule != 'null') ...<Widget>[
            const SizedBox(height: 2),
            Text(
              s.matricule,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 9.5, color: HelmPalette.graphite500),
            ),
          ],
          const SizedBox(height: 9),
          if (s.awarded) ...<Widget>[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                StatusBadge(label: s.distinctionLabel ?? '', bg: mention.bg, fg: mention.fg),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                MiniActionButton(
                  label: certBusy ? '…' : 'Certificat',
                  icon: Icons.picture_as_pdf_outlined,
                  onPressed: certBusy ? null : () => onCertificate(s),
                ),
                const SizedBox(width: 8),
                MiniActionButton(
                  label: sendBusy ? '…' : 'Envoyer',
                  icon: Icons.mail_outline,
                  filled: true,
                  onPressed: sendBusy ? null : () => onSend(s),
                ),
              ],
            ),
          ] else
            const StatusBadge(
              label: 'Aucune mention',
              bg: Color(0xFFF1F5F9),
              fg: Color(0xFF475569),
            ),
        ],
      ),
    );
  }
}
