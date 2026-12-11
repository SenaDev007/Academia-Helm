import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/export/export_service.dart';
import '../patronat_repository.dart';
import '../patronat_shell.dart';

// ═══════════════════════════════════════════════════════════════════════════
// SECTIONS ANALYSE ACADÉMIA FEDERIS — parité 100 % avec le portail web
// `/federis` (réplique mobile, mêmes libellés français, mêmes tableaux dans
// le même ordre, mêmes payloads d'export).
//
//   1. PatronatReportsSection
//      ⇔ apps/web-app/src/components/federis/FederisReportsPage.tsx
//      ⇔ apps/web-app/src/components/federis/reports/FederisStatsTab.tsx
//      ⇔ apps/web-app/src/components/federis/reports/FederisProcVerbalTab.tsx
//      ⇔ apps/web-app/src/components/federis/reports/FederisReportsShared.tsx
//      Rapports & Bilans institutionnels : sélecteur de rapport (onglets web
//      « Procès-verbal » / « Statistiques »), barre de périmètre par TYPE
//      d'examen (CEP | BEPC | Baccalauréat | CAP — compteur de candidats par
//      type) puis sélecteur de campagne ({code} — {name} ({statut})), et le
//      REGISTRE DES NOTES officiel (GET /federis/exams/:id/grades/registry —
//      repository.gradeSheet + gradeRegistry) comme source unique avant
//      génération :
//        · « Procès-verbal » : grand tableau (Matricule | Nom et prénoms |
//          matières avec Coef | Total | Coef | Moyenne | Rang), tri Ordre de
//          mérite / Ordre alphabétique, mini-tableaux « N premiers » /
//          « N derniers » (3/5/10), bouton « Générer PDF » →
//          repository.procVerbalPdf (POST /federis/exams/:id/reports/
//          proces-verbal, payload IDENTIQUE au web : sortMode, subjects,
//          students, top3, bottom3, top3Title, bottom3Title) → fichier
//          PV_<examen>.pdf partagé via ExportService ;
//        · « Statistiques » : onglets « Statistiques des notes » /
//          « Statistiques des moyennes », sous-onglets « Taux de réussite »
//          (G/F/T), « Intervalle » (0—3 … 16—20), « Meilleures notes » /
//          « Meilleures moyennes » (Top 3/5/10), graphique du nombre d'admis
//          par matière, bouton « Générer PDF » → repository.statsPdf
//          (POST /federis/exams/:id/reports/statistiques, payload IDENTIQUE
//          au web : mainTab, subTab, subjects, successRateRows, intervalRows,
//          bestRows, topN) → fichier Stats_<sous-onglet>_<examen>.pdf.
//
//   2. PatronatArchivesSection
//      ⇔ apps/web-app/src/components/federis/FederisArchivesPage.tsx
//      Archives : dossiers par année scolaire (repository.archives() →
//      ArchiveYear, badge « Analyse rétrospective », « Ouvrir le dossier »),
//      détail d'une année (repository.archiveYear(yearId)) MODULE PAR MODULE
//      en lecture seule : en-tête (badge « Année courante »/« Année archivée »,
//      « Consultation en lecture seule », « réseau national »), tuiles de
//      compteurs (Examens, Candidats, Centres, Matières, Écoles, Épreuves,
//      Notes saisies, Surveillants), tableau « Examens nationaux » avec
//      délibération (« Publiée », « X admis · Y refusés · Z% de réussite ») et
//      exports Excel officiels par examen (repository.excelExport →
//      GET /federis/exams/:id/excel/candidats|centres|surveillants — fichiers
//      {code}-candidats.xlsx / {code}-centres.xlsx / {code}-surveillants.xlsx),
//      puis listes « Matières » / « Écoles rattachées » / « Épreuves et
//      documents » (défilement plafonné comme le max-h-72 web).
//
//   Résilience : chaque chargement est protégé (try/catch + méthodes du
//   repository à repli silencieux) ; états de chargement (spinner) et états
//   vides (messages français identiques au web) ; retours utilisateur via
//   SnackBar ; génération d'exports sous ExportService.runWithLoader.
// ═══════════════════════════════════════════════════════════════════════════

// ─── Couleurs institutionnelles & tailwind (chaînes/teintes EXACTES web) ────

const Color _kNavy = kFederisNavy900; // blue-900 (accent actif web)
const Color _kGold = kFederisGold500; // fed-btn-gold

const Color _kSlate300 = Color(0xFFCBD5E1);
const Color _kSlate400 = Color(0xFF94A3B8);
const Color _kSlate500 = Color(0xFF64748B);
const Color _kSlate600 = Color(0xFF475569);
const Color _kSlate800 = Color(0xFF1E293B);
const Color _kSlate50 = Color(0xFFF8FAFC);
const Color _kSlate100 = Color(0xFFF1F5F9);
const Color _kSlate200 = Color(0xFFE2E8F0);

const Color _kRed600 = Color(0xFFDC2626);
const Color _kEmerald700 = Color(0xFF047857);
const Color _kAmber600 = Color(0xFFD97706);
const Color _kAmber700 = Color(0xFFB45309);

/// Ordre canonique des types d'examen — REPORT_EXAM_TYPES
/// (components/federis/reports/FederisReportsShared.tsx).
const List<(String, String)> _kExamTypes = <(String, String)>[
  ('CEP', 'CEP'),
  ('BEPC', 'BEPC'),
  ('BAC', 'Baccalauréat'),
  ('CAP', 'CAP'),
];

/// EXAM_STATUS_LABELS (hooks/useFederisExams.ts).
const Map<String, String> _kExamStatusLabels = <String, String>{
  'DRAFT': 'Brouillon',
  'REGISTRATION_OPEN': 'Inscriptions ouvertes',
  'REGISTRATION_CLOSED': 'Inscriptions closes',
  'IN_PROGRESS': 'En cours',
  'COMPLETED': 'Terminé',
  'DELIBERATED': 'Délibéré',
  'RESULTS_PUBLISHED': 'Résultats publiés',
  'CANCELLED': 'Annulé',
  'ARCHIVED': 'Archivé',
};

/// Humanisation française d'un statut inconnu (STATUS_WORD_FR web).
const Map<String, String> _kStatusWordsFr = <String, String>{
  'results': 'résultats',
  'published': 'publié(s)',
  'deliberated': 'délibéré',
  'archived': 'archivé',
  'cancelled': 'annulé',
  'completed': 'terminé',
  'draft': 'brouillon',
  'registration': 'inscriptions',
  'open': 'ouvertes',
  'closed': 'closes',
  'in': 'en',
  'progress': 'cours',
};

/// Libellé lisible d'un statut — même algorithme que getExamStatusLabel web.
String _examStatusLabel(String? status) {
  if (status == null || status.isEmpty) return '—';
  final String? direct =
      _kExamStatusLabels[status] ?? _kExamStatusLabels[status.toUpperCase()];
  if (direct != null) return direct;
  final List<String> words = status
      .toLowerCase()
      .split('_')
      .where((String w) => w.isNotEmpty)
      .map((String w) => _kStatusWordsFr[w] ?? w)
      .toList();
  final String label = words.join(' ');
  if (label.isEmpty) return status;
  return label[0].toUpperCase() + label.substring(1);
}

/// EXAM_STATUS_STYLES (bg, fg) — mêmes teintes tailwind que le web.
(Color, Color) _examStatusColors(String? status) {
  switch ((status ?? '').toUpperCase()) {
    case 'DRAFT':
      return (const Color(0xFFF3F4F6), const Color(0xFF1F2937));
    case 'REGISTRATION_OPEN':
      return (const Color(0xFFDBEAFE), const Color(0xFF1E40AF));
    case 'REGISTRATION_CLOSED':
      return (const Color(0xFFFEF9C3), const Color(0xFF854D0E));
    case 'IN_PROGRESS':
      return (const Color(0xFFDCFCE7), const Color(0xFF166534));
    case 'COMPLETED':
      return (const Color(0xFFF3E8FF), const Color(0xFF6B21A8));
    case 'DELIBERATED':
      return (const Color(0xFFCCFBF1), const Color(0xFF115E59));
    case 'RESULTS_PUBLISHED':
      return (const Color(0xFFD1FAE5), const Color(0xFF065F46));
    case 'CANCELLED':
      return (const Color(0xFFFEE2E2), const Color(0xFF991B1B));
    case 'ARCHIVED':
      return (const Color(0xFFF3F4F6), const Color(0xFF6B7280));
    default:
      return (const Color(0xFFF3F4F6), const Color(0xFF4B5563));
  }
}

/// Intervalles des notes — copie exacte du Helm
/// (components/federis/reports/FederisStatsTab.tsx).
const List<({String label, num min, num max})> _kIntervals =
    <({String label, num min, num max})>[
  (label: '0 — 3', min: 0, max: 3),
  (label: '3 — 7', min: 3, max: 7),
  (label: '7 — 9', min: 7, max: 9),
  (label: '9 — 10', min: 9, max: 10),
  (label: '10 — 12', min: 10, max: 12),
  (label: '12 — 14', min: 12, max: 14),
  (label: '14 — 16', min: 14, max: 16),
  (label: '16 — 20', min: 16, max: 20),
];

const List<String> _kMonthFr = <String>[
  'janv.',
  'févr.',
  'mars',
  'avr.',
  'mai',
  'juin',
  'juil.',
  'août',
  'sept.',
  'oct.',
  'nov.',
  'déc.',
];

/// fmtDate web — toLocaleDateString('fr-FR', { day:'2-digit', month:'short',
/// year:'numeric' }) → « 12 sept. 2025 ».
String _fmtDateFr(String? iso) {
  final DateTime? d = iso == null || iso.isEmpty ? null : DateTime.tryParse(iso);
  if (d == null) return '—';
  final String day = d.day.toString().padLeft(2, '0');
  return '$day ${_kMonthFr[d.month - 1]} ${d.year}';
}

/// toLocaleString('fr-FR') — séparation des milliers (espace fine).
String _fmtInt(int v) {
  final String digits = v.abs().toString();
  final StringBuffer out = StringBuffer();
  for (int i = 0; i < digits.length; i++) {
    out.write(digits[i]);
    final int rest = digits.length - i - 1;
    if (rest > 0 && rest % 3 == 0) out.write('\u202f');
  }
  return v < 0 ? '-${out.toString()}' : out.toString();
}

/// score.toFixed(2) web.
String _two(num? v) => v == null ? '—' : v.toStringAsFixed(2);

/// x.toFixed(1) + '%' web.
String _pct(num v) => '${v.toStringAsFixed(1)}%';

/// Affichage d'un nombre « brut JS » (12 → « 12 », 12.5 → « 12.5 »).
String _numStr(num v) =>
    v == v.roundToDouble() ? v.toInt().toString() : v.toString();

/// appreciationFor (lib/federis/grade-computations.ts) — échelle Helm.
String _appreciationFor(num? average) {
  if (average == null) return '—';
  if (average >= 16) return 'Très Bien';
  if (average >= 14) return 'Bien';
  if (average >= 12) return 'Assez Bien';
  if (average >= 10) return 'Passable';
  if (average >= 8) return 'Insuffisant';
  return 'Faible';
}

bool _isGirl(String? gender) =>
    gender == 'F' || gender == 'FEMALE' || gender == 'FEMME';
bool _isBoy(String? gender) => gender == 'M' || gender == 'MALE';

/// Abréviation d'une matière — priorité : préfixe du code > nom complet
/// (subjectAbbr — FederisProcVerbalTab.tsx).
String _subjectAbbr(String code, String name) {
  if (code.isNotEmpty) {
    final RegExpMatch? m = RegExp(r'^([A-Z]{2,6})').firstMatch(code);
    if (m != null) return m.group(1)!;
  }
  return name;
}

int? _intOrNull(dynamic v) => v is int ? v : (v is num ? v.toInt() : null);

/// Rangs denses (ex æquo) par valeur décroissante — miroir denseRanks web.
Map<String, int> _denseRanks(List<({String id, num? value})> entries) {
  final List<({String id, num value})> sorted = entries
      .where((({String id, num? value}) e) => e.value != null)
      .map((({String id, num? value}) e) => (id: e.id, value: e.value!))
      .toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final Map<String, int> ranks = <String, int>{};
  int current = 0;
  num? previous;
  for (final ({String id, num value}) e in sorted) {
    if (previous == null || e.value != previous) {
      current += 1;
      previous = e.value;
    }
    ranks[e.id] = current;
  }
  return ranks;
}

// ─── Modèles privés — registre des notes (réponse /grades/registry) ─────────

/// Matière du registre (subjects[] du payload web).
class _RegSubject {
  final String id;
  final String code;
  final String name;
  final num coefficient;
  const _RegSubject({
    required this.id,
    required this.code,
    required this.name,
    required this.coefficient,
  });
}

/// Ligne PV d'un candidat (payload du tableau ET du PDF backend — PvRow web).
class _PvRow {
  final String id;
  final String matricule;
  final String name;
  final String? gender;
  final String school;
  final Map<String, num?> subjectScores;
  final List<String> absents;
  final num total;
  final num totalCoef;
  final num? moyenne;
  final int? rang;
  const _PvRow({
    required this.id,
    required this.matricule,
    required this.name,
    required this.gender,
    required this.school,
    required this.subjectScores,
    required this.absents,
    required this.total,
    required this.totalCoef,
    required this.moyenne,
    required this.rang,
  });
}

/// Ligne « taux de réussite » (SuccessRow web).
class _Trio {
  final num boys;
  final num girls;
  final num total;
  const _Trio(this.boys, this.girls, this.total);
}

class _SuccessRow {
  final String subjectName;
  final _Trio present;
  final _Trio admitted;
  final _Trio passRate;
  final _Trio failRate;
  const _SuccessRow({
    required this.subjectName,
    required this.present,
    required this.admitted,
    required this.passRate,
    required this.failRate,
  });
}

/// Ligne « intervalle » (IntervalRow web).
class _IntervalRow {
  final String subjectName;
  final int effectif;
  final List<({String label, int count})> intervals;
  const _IntervalRow({
    required this.subjectName,
    required this.effectif,
    required this.intervals,
  });
}

/// Ligne « meilleures notes » (BestRow web).
class _BestRow {
  final String matricule;
  final String name;
  final String school;
  final num score;
  final String appreciation;
  const _BestRow({
    required this.matricule,
    required this.name,
    required this.school,
    required this.score,
    required this.appreciation,
  });
}

/// Moyenne générale d'un candidat (registre officiel).
class _AvgRow {
  final String id;
  final String matricule;
  final String name;
  final String school;
  final String? gender;
  final num? moyenne;
  const _AvgRow({
    required this.id,
    required this.matricule,
    required this.name,
    required this.school,
    required this.gender,
    required this.moyenne,
  });
}

// ─── Modèles privés — détail d'une année d'archives (/archives/:yearId) ─────

class _ArchDepartment {
  final String name;
  final String? territoryName;
  const _ArchDepartment({required this.name, this.territoryName});

  static _ArchDepartment? of(dynamic v) {
    if (v is Map<String, dynamic>) {
      return _ArchDepartment(
        name: (v['name'] ?? '').toString(),
        territoryName: sOf(v['territoryName']),
      );
    }
    return null;
  }

  String get display => territoryName ?? name;
}

class _ArchYear {
  final String id;
  final String label;
  final String name;
  final String? startDate;
  final String? endDate;
  final bool isCurrent;
  const _ArchYear({
    required this.id,
    required this.label,
    required this.name,
    this.startDate,
    this.endDate,
    required this.isCurrent,
  });
}

class _ArchCounts {
  final int exams;
  final int candidates;
  final int centers;
  final int subjects;
  final int papers;
  final int schools;
  final int supervisors;
  final int results;
  const _ArchCounts({
    required this.exams,
    required this.candidates,
    required this.centers,
    required this.subjects,
    required this.papers,
    required this.schools,
    required this.supervisors,
    required this.results,
  });
}

class _ArchDeliberation {
  final String status;
  final String? deliberatedAt;
  final int passedCount;
  final int failedCount;
  final num successRate;
  const _ArchDeliberation({
    required this.status,
    this.deliberatedAt,
    required this.passedCount,
    required this.failedCount,
    required this.successRate,
  });
}

class _ArchExam {
  final String id;
  final String code;
  final String name;
  final String examType;
  final String status;
  final String? startDate;
  final String? endDate;
  final _ArchDepartment? department;
  final int centersCount;
  final int candidatesCount;
  final int subjectsCount;
  final int resultsCount;
  final _ArchDeliberation? deliberation;
  const _ArchExam({
    required this.id,
    required this.code,
    required this.name,
    required this.examType,
    required this.status,
    this.startDate,
    this.endDate,
    this.department,
    required this.centersCount,
    required this.candidatesCount,
    required this.subjectsCount,
    required this.resultsCount,
    this.deliberation,
  });
}

class _ArchSubject {
  final String id;
  final String name;
  final String code;
  final String examType;
  final String? series;
  final num? coefficient;
  const _ArchSubject({
    required this.id,
    required this.name,
    required this.code,
    required this.examType,
    this.series,
    this.coefficient,
  });
}

class _ArchPaper {
  final String id;
  final String title;
  final String? subject;
  final String examCategory;
  final String status;
  final String? updatedAt;
  const _ArchPaper({
    required this.id,
    required this.title,
    this.subject,
    required this.examCategory,
    required this.status,
    this.updatedAt,
  });
}

class _ArchSchool {
  final String id;
  final String name;
  final String status;
  final _ArchDepartment? department;
  final int candidatesCount;
  const _ArchSchool({
    required this.id,
    required this.name,
    required this.status,
    this.department,
    required this.candidatesCount,
  });
}

class _ArchDetail {
  final _ArchYear year;
  final bool isNational;
  final _ArchCounts counts;
  final List<_ArchExam> exams;
  final List<_ArchSubject> subjects;
  final List<_ArchPaper> papers;
  final List<_ArchSchool> schools;
  const _ArchDetail({
    required this.year,
    required this.isNational,
    required this.counts,
    required this.exams,
    required this.subjects,
    required this.papers,
    required this.schools,
  });

  factory _ArchDetail.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> year =
        (j['year'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
    final Map<String, dynamic> counts =
        (j['counts'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
    return _ArchDetail(
      year: _ArchYear(
        id: (year['id'] ?? '').toString(),
        label: (year['label'] ?? year['name'] ?? '').toString(),
        name: (year['name'] ?? year['label'] ?? '').toString(),
        startDate: sOf(year['startDate']),
        endDate: sOf(year['endDate']),
        isCurrent: bOf(year['isCurrent']),
      ),
      isNational: bOf(j['isNational']),
      counts: _ArchCounts(
        exams: iOf(counts['exams']),
        candidates: iOf(counts['candidates']),
        centers: iOf(counts['centers']),
        subjects: iOf(counts['subjects']),
        papers: iOf(counts['papers']),
        schools: iOf(counts['schools']),
        supervisors: iOf(counts['supervisors']),
        results: iOf(counts['results']),
      ),
      exams: listOf(j['exams'])
          .map((Map<String, dynamic> e) => _ArchExam(
                id: (e['id'] ?? '').toString(),
                code: (e['code'] ?? '').toString(),
                name: (e['name'] ?? '').toString(),
                examType: (e['examType'] ?? '').toString(),
                status: (e['status'] ?? '').toString(),
                startDate: sOf(e['startDate']),
                endDate: sOf(e['endDate']),
                department: _ArchDepartment.of(e['department']),
                centersCount: iOf(e['centersCount']),
                candidatesCount: iOf(e['candidatesCount']),
                subjectsCount: iOf(e['subjectsCount']),
                resultsCount: iOf(e['resultsCount']),
                deliberation: e['deliberation'] == null
                    ? null
                    : _ArchDeliberation(
                        status: ((e['deliberation']
                                as Map<String, dynamic>)['status'] ??
                            '')
                            .toString(),
                        deliberatedAt:
                            sOf((e['deliberation'] as Map<String, dynamic>)['deliberatedAt']),
                        passedCount: iOf(
                            (e['deliberation'] as Map<String, dynamic>)['passedCount']),
                        failedCount: iOf(
                            (e['deliberation'] as Map<String, dynamic>)['failedCount']),
                        successRate: nOf((e['deliberation']
                                as Map<String, dynamic>)['successRate']) ??
                            0,
                      ),
              ))
          .toList(),
      subjects: listOf(j['subjects'])
          .map((Map<String, dynamic> s) => _ArchSubject(
                id: (s['id'] ?? '').toString(),
                name: (s['name'] ?? '').toString(),
                code: (s['code'] ?? '').toString(),
                examType: (s['examType'] ?? '').toString(),
                series: sOf(s['series']),
                coefficient: nOf(s['coefficient']),
              ))
          .toList(),
      papers: listOf(j['papers'])
          .map((Map<String, dynamic> p) => _ArchPaper(
                id: (p['id'] ?? '').toString(),
                title: (p['title'] ?? '').toString(),
                subject: sOf(p['subject']),
                examCategory: (p['examCategory'] ?? '').toString(),
                status: (p['status'] ?? '').toString(),
                updatedAt: sOf(p['updatedAt']),
              ))
          .toList(),
      schools: listOf(j['schools'])
          .map((Map<String, dynamic> s) => _ArchSchool(
                id: (s['id'] ?? '').toString(),
                name: (s['name'] ?? '').toString(),
                status: (s['status'] ?? '').toString(),
                department: _ArchDepartment.of(s['department']),
                candidatesCount: iOf(s['candidatesCount']),
              ))
          .toList(),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Widgets privés partagés (pattern fed-* du portail web)
// ═══════════════════════════════════════════════════════════════════════════

/// fed-card — carte blanche à bordure grise, comme le portail web.
class _FedCard extends StatelessWidget {
  const _FedCard({required this.child, this.padding, this.color});

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding ?? const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color ?? Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: child,
    );
  }
}

/// fed-badge — pastille du bandeau d'en-tête web.
class _FedBadge extends StatelessWidget {
  const _FedBadge(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xFFEFF6FF),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          text.toUpperCase(),
          style: const TextStyle(
            fontSize: 9.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
            color: Color(0xFF1E3A8A),
          ),
        ),
      ),
    );
  }
}

/// Bandeau d'erreur rouge (bg-red-50 border-red-200 text-red-800 web).
class _FedBannerError extends StatelessWidget {
  const _FedBannerError(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        border: Border.all(color: const Color(0xFFFECACA)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: Color(0xFF991B1B),
        ),
      ),
    );
  }
}

/// Carte de chargement (fed-card py-12 + Loader2 web).
class _FedLoadingCard extends StatelessWidget {
  const _FedLoadingCard(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return _FedCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
      child: Column(
        children: <Widget>[
          const SizedBox(
            width: 26,
            height: 26,
            child: CircularProgressIndicator(strokeWidth: 2.6, color: _kNavy),
          ),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: _kSlate400,
            ),
          ),
        ],
      ),
    );
  }
}

/// Carte d'état vide (fed-card py-12 texte slate-400 web).
class _FedEmptyCard extends StatelessWidget {
  const _FedEmptyCard(this.message, {this.icon = Icons.inbox});

  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return _FedCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 40),
      child: Column(
        children: <Widget>[
          Icon(icon, size: 32, color: _kSlate300),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: _kSlate400,
            ),
          ),
        ],
      ),
    );
  }
}

/// Onglet de rapport — REPORT_TABS (actif bg-blue-900/blanc, inactif bordure).
class _ReportTabButton extends StatelessWidget {
  const _ReportTabButton({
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
      color: active ? _kNavy : Colors.white,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: active ? _kNavy : const Color(0xFFDBEAFE),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: active ? Colors.white : _kSlate500,
            ),
          ),
        ),
      ),
    );
  }
}

/// Barre d'onglets par TYPE d'examen — ExamScopeBar web (CEP en tête, onglet
/// actif navy, compteur de candidats par type).
class _FedTypeTabs extends StatelessWidget {
  const _FedTypeTabs({
    required this.active,
    required this.visibleTypes,
    required this.counts,
    required this.onSelect,
  });

  final String active;
  final List<String> visibleTypes;
  final Map<String, int> counts;
  final ValueChanged<String> onSelect;

  Widget _tab(String id, String label) {
    final bool isActive = active == id;
    final int count = counts[id] ?? 0;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => onSelect(id),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: isActive ? _kNavy : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isActive ? _kNavy : _kSlate200,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              label.toUpperCase(),
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.5,
                color: isActive ? Colors.white : _kSlate600,
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: isActive
                    ? Colors.white.withValues(alpha: 0.2)
                    : _kSlate100,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '$count',
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  color: isActive ? Colors.white : _kSlate500,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // visibleTypes web : types d'examen ayant AU MOINS UNE campagne
    // (le compteur peut être 0 — candidats non encore inscrits).
    return Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
      for (final (String, String) t in _kExamTypes)
        if (visibleTypes.contains(t.$1)) _tab(t.$1, t.$2),
    ]);
  }
}

/// Pastille de statut d'examen (getExamStatusLabel + getExamStatusStyles web).
class _FedStatusChip extends StatelessWidget {
  const _FedStatusChip({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final (Color, Color) c = _examStatusColors(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: c.$1,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        _examStatusLabel(status).toUpperCase(),
        style: TextStyle(
          fontSize: 8.5,
          fontWeight: FontWeight.w800,
          color: c.$2,
        ),
      ),
    );
  }
}

/// Petit chip générique (badges des cartes de contrôle web).
class _FedChip extends StatelessWidget {
  const _FedChip({
    required this.label,
    this.bg = _kSlate50,
    this.fg = _kSlate500,
    this.borderColor = _kSlate200,
    this.icon,
    this.uppercase = true,
  });

  final String label;
  final Color bg;
  final Color fg;
  final Color borderColor;
  final IconData? icon;
  final bool uppercase;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 5),
          ],
          Text(
            uppercase ? label.toUpperCase() : label,
            style: TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

/// En-tête de carte de tableau (px-6 py-3 bg-[#f7f9fc] border-b web).
class _FedCardHeader extends StatelessWidget {
  const _FedCardHeader({required this.title, this.trailing, this.hint});

  final String title;
  final Widget? trailing;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: const BoxDecoration(
        color: Color(0xFFF7F9FC),
        border: Border(bottom: BorderSide(color: _kSlate100)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF1E3A8A),
                  ),
                ),
                if (hint != null) ...<Widget>[
                  const SizedBox(height: 3),
                  Text(
                    hint!,
                    style: const TextStyle(
                        fontSize: 10.5, color: _kSlate400),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...<Widget>[const SizedBox(width: 8), trailing!],
        ],
      ),
    );
  }
}

/// Bouton doré fed-btn-gold (« Générer PDF » / « Génération… »).
class _FedGoldButton extends StatelessWidget {
  const _FedGoldButton({
    required this.label,
    required this.busy,
    this.onPressed,
    this.icon = Icons.download,
  });

  final String label;
  final bool busy;
  final VoidCallback? onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final bool disabled = busy || onPressed == null;
    return Material(
      color: disabled ? _kGold.withValues(alpha: 0.6) : _kGold,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: disabled ? null : onPressed,
        child: Padding(
          padding:
              const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              busy
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: _kNavy),
                    )
                  : Icon(icon, size: 15, color: _kNavy),
              const SizedBox(width: 8),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: _kNavy,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Petit sélecteur déroulant compact (fed-input-light web).
class _FedMiniDropdown extends StatelessWidget {
  const _FedMiniDropdown({
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String value;
  final List<(String, String)> items;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<String>(
      value: value,
      isDense: true,
      isExpanded: false,
      onChanged: (String? v) {
        if (v != null) onChanged(v);
      },
      style: const TextStyle(
          fontSize: 11.5, fontWeight: FontWeight.w700, color: _kSlate800),
      decoration: InputDecoration(
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: _kSlate200),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide(color: _kNavy.withValues(alpha: 0.5)),
        ),
      ),
      items: <DropdownMenuItem<String>>[
        for (final (String, String) it in items)
          DropdownMenuItem<String>(value: it.$1, child: Text(it.$2)),
      ],
    );
  }
}

/// Onglet souligné (main tabs / sous-onglets « Statistiques » web).
class _FedUnderTab extends StatelessWidget {
  const _FedUnderTab({
    required this.label,
    required this.icon,
    required this.active,
    required this.onTap,
    this.small = false,
  });

  final String label;
  final IconData icon;
  final bool active;
  final VoidCallback onTap;
  final bool small;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(
            horizontal: small ? 10 : 14,
            vertical: small ? 6 : 9),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              width: 2,
              color: active ? _kNavy : Colors.transparent,
            ),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              icon,
              size: small ? 12 : 15,
              color: active ? _kNavy : (small ? _kSlate400 : _kSlate500),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: small ? 11 : 12.5,
                fontWeight: FontWeight.w600,
                color: active ? _kNavy : (small ? _kSlate400 : _kSlate500),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tuile de compteur (CountTile — détail Archives web).
class _FedCountTile extends StatelessWidget {
  const _FedCountTile({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _kSlate50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _kSlate200),
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: _kSlate200),
            ),
            child: Icon(icon, size: 16, color: const Color(0xFF1E40AF)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF1E3A8A),
                  ),
                ),
                Text(
                  label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 8.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.4,
                    color: _kSlate400,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Aides « tableaux à largeurs fixes » (overflow-x-auto des tableaux web) ──

/// Cellule de tableau à largeur fixe.
Widget _fxCell(
  double width,
  Widget child, {
  EdgeInsetsGeometry padding =
      const EdgeInsets.symmetric(horizontal: 7, vertical: 8),
  Alignment alignment = Alignment.centerLeft,
}) {
  return Container(
    width: width,
    padding: padding,
    alignment: alignment,
    child: child,
  );
}

/// Cellule d'en-tête (thead bg-slate-100, text-[10px] font-black uppercase).
Widget _fxHead(
  double width,
  String label, {
  Alignment alignment = Alignment.center,
  bool uppercase = true,
  Color color = _kSlate500,
  double size = 9.5,
}) {
  return Container(
    width: width,
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
    alignment: alignment,
    child: Text(
      uppercase ? label.toUpperCase() : label,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontSize: size,
        fontWeight: FontWeight.w900,
        color: color,
      ),
    ),
  );
}

/// Ligne à largeur fixe (zebra via [bg]).
Widget _fxRow(double width, List<Widget> cells, {Color? bg}) {
  return Container(width: width, color: bg, child: Row(children: cells));
}

/// Texte de cellule.
Text _fxText(
  String s, {
  double size = 11,
  FontWeight weight = FontWeight.w400,
  Color color = _kSlate600,
  bool mono = false,
  int? maxLines,
}) {
  return Text(
    s,
    maxLines: maxLines,
    overflow: maxLines == null ? null : TextOverflow.ellipsis,
    style: TextStyle(
      fontSize: size,
      fontWeight: weight,
      color: color,
      fontFamily: mono ? 'monospace' : null,
    ),
  );
}

// ═══════════════════════════════════════════════════════════════════════════
// 1. PATRONAT REPORTS SECTION
//    ⇔ FederisReportsPage.tsx + reports/FederisProcVerbalTab.tsx
//      + reports/FederisStatsTab.tsx + reports/FederisReportsShared.tsx
// ═══════════════════════════════════════════════════════════════════════════

class PatronatReportsSection extends ConsumerStatefulWidget {
  const PatronatReportsSection({super.key});

  @override
  ConsumerState<PatronatReportsSection> createState() =>
      _PatronatReportsSectionState();
}

class _PatronatReportsSectionState
    extends ConsumerState<PatronatReportsSection> {
  PatronatRepository? _repo;
  List<FederisExam> _exams = const <FederisExam>[];
  bool _examsLoading = true;
  String? _examsError;

  // Sélecteur de rapport — ReportKind web (PV | STATS ; le 3e onglet web
  // « Bilan de session » est consolidé hors périmètre de la réplique mobile).
  String _reportTab = 'PV';

  // Périmètre examens par type (useExamTypeScope web).
  String _activeType = '';
  String? _examId;

  // Registre des notes (useExamRegistry web — GET /grades/registry).
  bool _regLoading = false;
  String? _regError;
  String _regExamCode = '';
  String _regExamName = '';
  bool _regIsPrimary = false;
  List<_RegSubject> _subjects = const <_RegSubject>[];
  List<_PvRow> _students = const <_PvRow>[];

  // Onglet Procès-verbal (contrôles web).
  String _sortMode = 'merite'; // 'merite' | 'alphabetique'
  int _topN = 3;

  // Onglet Statistiques (onglets web).
  String _statsMainTab = 'notes'; // 'notes' | 'moyennes'
  String _statsSubTab = 'taux-reussite'; // 'taux-reussite'|'intervalle'|'meilleurs'

  bool _generating = false;

  PatronatRepository get repo =>
      _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);

  @override
  void initState() {
    super.initState();
    _loadExams();
  }

  // ── Périmètre (miroir useExamTypeScope) ───────────────────────────────────

  FederisExam? get _selectedExam {
    for (final FederisExam e in _exams) {
      if (e.id == _examId) return e;
    }
    return null;
  }

  String _typeOf(FederisExam e) => e.examType.isEmpty ? 'CEP' : e.examType;

  List<String> get _visibleTypes {
    final List<String> out = <String>[];
    for (final (String, String) t in _kExamTypes) {
      if (_exams.any((FederisExam e) => _typeOf(e) == t.$1)) out.add(t.$1);
    }
    return out;
  }

  Map<String, int> get _typeCounts {
    final Map<String, int> counts = <String, int>{};
    for (final FederisExam e in _exams) {
      final String t = _typeOf(e);
      counts[t] = (counts[t] ?? 0) + e.candidatesCount;
    }
    return counts;
  }

  List<FederisExam> get _activeTypeExams => _exams
      .where((FederisExam e) => _typeOf(e) == _activeType)
      .toList();

  /// Code d'examen pour les noms de fichiers web
  /// (selectedExam?.code ?? 'examen' — repli : libellé puis type).
  String get _examFileTag {
    if (_regExamCode.isNotEmpty) return _regExamCode;
    final FederisExam? ex = _selectedExam;
    if (ex != null) {
      if (ex.label != null && ex.label!.isNotEmpty) return ex.label!;
      if (ex.examType.isNotEmpty) return ex.examType;
    }
    return 'examen';
  }

  /// « {name} ({code}) » — examLabel web.
  String get _examLabel {
    if (_regExamName.isNotEmpty) {
      return '$_regExamName ($_regExamCode)';
    }
    return _selectedExam?.label ?? '';
  }

  Future<void> _loadExams() async {
    setState(() {
      _examsLoading = true;
      _examsError = null;
    });
    try {
      final List<FederisExam> exams = await repo.exams();
      if (!mounted) return;
      setState(() {
        _exams = exams;
        _examsLoading = false;
      });
      // Sélection par défaut : premier type visible → première campagne
      // (miroir useFederisExams + useExamTypeScope.switchType).
      if (_examId == null || !_exams.any((FederisExam e) => e.id == _examId)) {
        _switchType(_visibleTypes.isNotEmpty ? _visibleTypes.first : '');
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _examsLoading = false;
        _examsError =
            'Impossible de charger les données des rapports. Veuillez réessayer.';
      });
    }
  }

  void _switchType(String type) {
    final List<FederisExam> list = _exams
        .where((FederisExam e) => _typeOf(e) == type)
        .toList();
    setState(() => _activeType = type);
    if (list.isNotEmpty && list.first.id != _examId) {
      setState(() => _examId = list.first.id);
      _loadRegistry();
    }
  }

  void _selectExam(String? id) {
    if (id == null || id == _examId) return;
    setState(() => _examId = id);
    _loadRegistry();
  }

  // ── Registre des notes (source unique avant génération — comme le web) ────

  Future<void> _loadRegistry() async {
    final String? examId = _examId;
    if (examId == null) return;
    setState(() {
      _regLoading = true;
      _regError = null;
    });
    try {
      // Registre officiel : grille détaillée (subjects/candidates/scores/
      // computed/rank — même dataset que /grades/registry) + lignes du
      // registre simplifié (gradeRegistry) en consolidation et repli.
      final Map<String, dynamic>? sheet = await repo.gradeSheet(examId);
      final List<RegistryRow> registry = await repo.gradeRegistry(examId);
      if (!mounted) return;
      if (sheet == null && registry.isEmpty) {
        setState(() {
          _regLoading = false;
          _regError = 'Impossible de charger les données de l’examen.';
          _subjects = const <_RegSubject>[];
          _students = const <_PvRow>[];
        });
        return;
      }
      _applyRegistry(sheet, registry);
      if (!mounted) return;
      setState(() => _regLoading = false);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _regLoading = false;
        _regError = 'Impossible de charger les données de l’examen.';
        _subjects = const <_RegSubject>[];
        _students = const <_PvRow>[];
      });
    }
  }

  void _applyRegistry(
      Map<String, dynamic>? sheet, List<RegistryRow> registry) {
    // Exam (code + nom + modèle isPrimary — même lecture que le web).
    final Map<String, dynamic> exam =
        (sheet?['exam'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
    _regExamCode = (exam['code'] ?? '').toString();
    _regExamName = (exam['name'] ?? exam['label'] ?? '').toString();
    if (_regExamName.isEmpty) {
      _regExamName = _selectedExam?.label ?? _examFileTag;
    }
    _regIsPrimary = bOf(exam['isPrimary']);

    // Subjects (id/name/code/coefficient).
    _subjects = listOf(sheet?['subjects'])
        .map((Map<String, dynamic> s) => _RegSubject(
              id: (s['id'] ?? '').toString(),
              code: (s['code'] ?? '').toString(),
              name: (s['name'] ?? '').toString(),
              coefficient: nOf(s['coefficient']) ?? 1,
            ))
        .toList();

    final Map<String, RegistryRow> regById = <String, RegistryRow>{
      for (final RegistryRow r in registry) r.candidateId: r,
    };

    final List<_PvRow> rows = <_PvRow>[];
    final List<Map<String, dynamic>> candidates = listOf(
        sheet?['candidates'] ?? sheet?['rows'] ?? sheet?['data']);
    for (final Map<String, dynamic> c in candidates) {
      final String id = (c['id'] ?? '').toString();
      final RegistryRow? reg = regById[id];
      final Map<String, dynamic>? computed =
          c['computed'] as Map<String, dynamic>?;
      final Map<String, dynamic> scores =
          (c['scores'] as Map<String, dynamic>?) ?? const <String, dynamic>{};
      final Map<String, num?> subjectScores = <String, num?>{};
      final List<String> absents = <String>[];
      for (final _RegSubject s in _subjects) {
        final dynamic cell = scores[s.id];
        if (cell is Map<String, dynamic> &&
            bOf(cell['isAbsent'])) {
          subjectScores[s.id] = null;
          absents.add(s.id);
        } else if (cell is Map<String, dynamic>) {
          subjectScores[s.id] = nOf(cell['score']);
        } else {
          subjectScores[s.id] = null;
        }
      }
      // Total / Coef selon le MODÈLE EFFECTIF (comme le PV Helm : Σ note×coef
      // et Σ coef au modèle pondéré, Σ notes et nb matières au modèle simple).
      final num total = _regIsPrimary
          ? (nOf(computed?['total']) ?? 0)
          : (nOf(computed?['totalNotesCoef']) ?? 0);
      final num totalCoef = _regIsPrimary
          ? (nOf(computed?['nbEval']) ?? 0)
          : (nOf(computed?['totalCoef']) ?? 0);
      final num? finalAverage = nOf(computed?['finalAverage']);
      final num? regAverage =
          (reg != null && reg.average > 0) ? reg.average : null;
      rows.add(_PvRow(
        id: id,
        matricule: (c['matricule'] ?? '').toString(),
        name: '${(c['lastName'] ?? '')} ${(c['firstName'] ?? '')}'.trim(),
        gender: sOf(c['gender']),
        school: (c['school'] ?? '—').toString(),
        subjectScores: subjectScores,
        absents: absents,
        total: total,
        totalCoef: totalCoef,
        moyenne: finalAverage ?? regAverage,
        rang: _intOrNull(c['rank']),
      ));
    }

    // Repli : lignes du registre simplifié (gradeRegistry) si la grille
    // détaillée n'a rien renvoyé — notes par matière du registre, moyenne
    // officielle et rangs denses recalculés (comme le backend).
    if (rows.isEmpty && registry.isNotEmpty) {
      final Map<String, int> ranks = _denseRanks(registry
          .map((RegistryRow r) => (
                id: r.candidateId,
                value: r.average > 0 ? r.average : null,
              ))
          .toList());
      for (final RegistryRow r in registry) {
        final Map<String, num?> scores = <String, num?>{
          for (final _RegSubject s in _subjects) s.id: r.grades[s.id],
        };
        final int evalCount =
            scores.values.where((num? v) => v != null).length;
        num coefTotal = 0;
        for (final _RegSubject s in _subjects) {
          if (r.grades[s.id] != null) coefTotal += s.coefficient;
        }
        rows.add(_PvRow(
          id: r.candidateId,
          matricule: '',
          name: r.fullName,
          gender: null,
          school: '—',
          subjectScores: scores,
          absents: const <String>[],
          total: r.total,
          totalCoef: _regIsPrimary ? evalCount : coefTotal,
          moyenne: r.average > 0 ? r.average : null,
          rang: ranks[r.candidateId],
        ));
      }
    }

    _students = rows;
  }

  // ── Dérivés Procès-verbal (miroir FederisProcVerbalTab) ───────────────────

  List<_PvRow> get _sortedStudents {
    final List<_PvRow> list = List<_PvRow>.from(_students);
    if (_sortMode == 'alphabetique') {
      list.sort((_PvRow a, _PvRow b) => a.name.compareTo(b.name));
    } else {
      list.sort((_PvRow a, _PvRow b) => (a.rang ?? 1073741823)
          .compareTo(b.rang ?? 1073741823));
    }
    return list;
  }

  List<_PvRow> get _topRows {
    final List<_PvRow> list = List<_PvRow>.from(_students)
      ..sort((_PvRow a, _PvRow b) =>
          (a.rang ?? 1073741823).compareTo(b.rang ?? 1073741823));
    return list.take(_topN).toList();
  }

  List<_PvRow> get _bottomRows {
    final Set<String> topIds =
        _topRows.map((_PvRow s) => s.id).toSet();
    final List<_PvRow> list = _students
        .where((_PvRow s) {
          if (topIds.contains(s.id)) return false;
          final num? m = s.moyenne;
          return m == null || m < 10;
        })
        .toList()
      ..sort((_PvRow a, _PvRow b) => (a.moyenne ?? -1).compareTo(b.moyenne ?? -1));
    return list.take(_topN).toList();
  }

  // ── Dérivés Statistiques (miroir FederisStatsTab) ─────────────────────────

  /// Note effective d'un candidat dans une matière (null si absent/saisie).
  num? _effectiveScore(_PvRow c, String subjectId) =>
      c.absents.contains(subjectId) ? null : c.subjectScores[subjectId];

  List<_AvgRow> get _studentAverages {
    final List<_AvgRow> list = _students
        .map((_PvRow st) => _AvgRow(
              id: st.id,
              matricule: st.matricule,
              name: st.name,
              school: st.school,
              gender: st.gender,
              moyenne: st.moyenne,
            ))
        .toList()
      ..sort((_AvgRow a, _AvgRow b) =>
          (b.moyenne ?? -1).compareTo(a.moyenne ?? -1));
    return list;
  }

  /// Taux de réussite — par matière (mode notes) ou « Moyenne générale ».
  List<_SuccessRow> get _successRows {
    if (_statsMainTab == 'notes') {
      return _subjects.map((_RegSubject subj) {
        final List<_PvRow> present = _students
            .where((_PvRow c) => _effectiveScore(c, subj.id) != null)
            .toList();
        final List<_PvRow> boys =
            present.where((_PvRow c) => _isBoy(c.gender)).toList();
        final List<_PvRow> girls =
            present.where((_PvRow c) => _isGirl(c.gender)).toList();
        final List<_PvRow> admitted = present
            .where((_PvRow c) => (_effectiveScore(c, subj.id) ?? -1) >= 10)
            .toList();
        final int admittedBoys =
            admitted.where((_PvRow c) => _isBoy(c.gender)).length;
        final int admittedGirls =
            admitted.where((_PvRow c) => _isGirl(c.gender)).length;
        final int total = present.length;
        return _SuccessRow(
          subjectName: subj.name,
          present: _Trio(boys.length, girls.length, total),
          admitted: _Trio(admittedBoys, admittedGirls, admitted.length),
          passRate: _Trio(
            boys.isEmpty ? 0 : (admittedBoys / boys.length) * 100,
            girls.isEmpty ? 0 : (admittedGirls / girls.length) * 100,
            total == 0 ? 0 : (admitted.length / total) * 100,
          ),
          failRate: _Trio(
            boys.isEmpty ? 0 : ((boys.length - admittedBoys) / boys.length) * 100,
            girls.isEmpty
                ? 0
                : ((girls.length - admittedGirls) / girls.length) * 100,
            total == 0 ? 0 : ((total - admitted.length) / total) * 100,
          ),
        );
      }).toList();
    }
    final List<_AvgRow> present = _studentAverages
        .where((_AvgRow s) => s.moyenne != null)
        .toList();
    final List<_AvgRow> boys =
        present.where((_AvgRow s) => _isBoy(s.gender)).toList();
    final List<_AvgRow> girls =
        present.where((_AvgRow s) => _isGirl(s.gender)).toList();
    final List<_AvgRow> admitted =
        present.where((_AvgRow s) => (s.moyenne ?? 0) >= 10).toList();
    final int admittedBoys =
        admitted.where((_AvgRow s) => _isBoy(s.gender)).length;
    final int admittedGirls =
        admitted.where((_AvgRow s) => _isGirl(s.gender)).length;
    final int total = present.length;
    return <_SuccessRow>[
      _SuccessRow(
        subjectName: 'Moyenne générale',
        present: _Trio(boys.length, girls.length, total),
        admitted: _Trio(admittedBoys, admittedGirls, admitted.length),
        passRate: _Trio(
          boys.isEmpty ? 0 : (admittedBoys / boys.length) * 100,
          girls.isEmpty ? 0 : (admittedGirls / girls.length) * 100,
          total == 0 ? 0 : (admitted.length / total) * 100,
        ),
        failRate: _Trio(
          boys.isEmpty ? 0 : ((boys.length - admittedBoys) / boys.length) * 100,
          girls.isEmpty
              ? 0
              : ((girls.length - admittedGirls) / girls.length) * 100,
          total == 0 ? 0 : ((total - admitted.length) / total) * 100,
        ),
      ),
    ];
  }

  /// Intervalle des notes / des moyennes.
  List<_IntervalRow> get _intervalRows {
    if (_statsMainTab == 'notes') {
      return _subjects.map((_RegSubject subj) {
        final List<_PvRow> present = _students
            .where((_PvRow c) => _effectiveScore(c, subj.id) != null)
            .toList();
        final List<({String label, int count})> counts =
            _kIntervals
                .map((({String label, num min, num max}) interval) => (
                      label: interval.label,
                      count: present
                          .where((_PvRow c) {
                            final num score =
                                _effectiveScore(c, subj.id) ?? -1;
                            return score >= interval.min &&
                                (interval.max == 20
                                    ? score <= interval.max
                                    : score < interval.max);
                          })
                          .length,
                    ))
                .toList();
        return _IntervalRow(
            subjectName: subj.name,
            effectif: present.length,
            intervals: counts);
      }).toList();
    }
    final List<_AvgRow> present = _studentAverages
        .where((_AvgRow s) => s.moyenne != null)
        .toList();
    final List<({String label, int count})> counts = _kIntervals
        .map((({String label, num min, num max}) interval) => (
              label: interval.label,
              count: present
                  .where((_AvgRow s) {
                    final num moy = s.moyenne ?? -1;
                    return moy >= interval.min &&
                        (interval.max == 20
                            ? moy <= interval.max
                            : moy < interval.max);
                  })
                  .length,
            ))
        .toList();
    return <_IntervalRow>[
      _IntervalRow(
          subjectName: 'Moyenne générale',
          effectif: present.length,
          intervals: counts),
    ];
  }

  /// Meilleures notes (toutes matières) — tri décroissant (web).
  List<_BestRow> get _bestNotesRows {
    final List<_BestRow> all = <_BestRow>[];
    for (final _RegSubject subj in _subjects) {
      for (final _PvRow c in _students) {
        final num? score = _effectiveScore(c, subj.id);
        if (score != null) {
          all.add(_BestRow(
            matricule: c.matricule,
            name: c.name,
            school: c.school,
            score: score,
            appreciation: _appreciationFor(score),
          ));
        }
      }
    }
    all.sort((_BestRow a, _BestRow b) => b.score.compareTo(a.score));
    return all;
  }

  // ── Génération PDF (payload IDENTIQUE au front web) ───────────────────────

  Map<String, dynamic> _subjectsPayload() => _subjects
      .map((_RegSubject s) => <String, dynamic>{
            'id': s.id,
            'name': s.name,
            'code': s.code,
            'coefficient': s.coefficient,
          })
      .toList();

  Map<String, dynamic> _pvStudentJson(_PvRow st) => <String, dynamic>{
        'id': st.id,
        'matricule': st.matricule,
        'name': st.name,
        'gender': st.gender,
        'subjectScores': st.subjectScores,
        'absents': st.absents,
        'total': st.total,
        'totalCoef': st.totalCoef,
        'moyenne': st.moyenne,
        'rang': st.rang ?? 0,
      };

  Future<void> _generatePv() async {
    final String? examId = _examId;
    if (examId == null || _students.isEmpty) return; // garde web
    final Map<String, dynamic> body = <String, dynamic>{
      'sortMode': _sortMode,
      'subjects': _subjectsPayload(),
      'students': _students.map(_pvStudentJson).toList(),
      'top3': _topRows.map(_pvStudentJson).toList(),
      'bottom3': _bottomRows.map(_pvStudentJson).toList(),
      'top3Title': '$_topN premiers',
      'bottom3Title': '$_topN derniers',
    };
    final String fileName = 'PV_$_examFileTag.pdf';
    setState(() => _generating = true);
    await ExportService.runWithLoader(
      context,
      'Génération du procès-verbal PDF…',
      'Procès-verbal PDF généré.',
      () async {
        final Uint8List? bytes = await repo.procVerbalPdf(examId, body);
        if (bytes == null || bytes.isEmpty) return false;
        return ExportService.shareBytes(
          bytes: bytes,
          fileName: fileName,
          text: 'Procès-verbal officiel — Academia Federis.',
        );
      },
    );
    if (mounted) setState(() => _generating = false);
  }

  Future<void> _generateStats() async {
    final String? examId = _examId;
    if (examId == null || _subjects.isEmpty) return; // garde web
    final bool notes = _statsMainTab == 'notes';
    final List<Map<String, dynamic>> bestRows;
    if (notes) {
      bestRows = _bestNotesRows
          .take(_topN)
          .map((_BestRow b) => <String, dynamic>{
                'matricule': b.matricule,
                'name': b.name,
                'school': b.school,
                'score': b.score,
                'appreciation': b.appreciation,
              })
          .toList();
    } else {
      bestRows = _studentAverages
          .take(_topN)
          .map((_AvgRow s) => <String, dynamic>{
                'matricule': s.matricule,
                'name': s.name,
                'school': s.school,
                'score': s.moyenne ?? 0,
                'appreciation': _appreciationFor(s.moyenne),
              })
          .toList();
    }
    final Map<String, dynamic> body = <String, dynamic>{
      'mainTab': _statsMainTab,
      'subTab': _statsSubTab,
      'subjects': _subjectsPayload(),
      'successRateRows': _successRows
          .map((_SuccessRow r) => <String, dynamic>{
                'subjectName': r.subjectName,
                'present': <String, dynamic>{
                  'boys': r.present.boys,
                  'girls': r.present.girls,
                  'total': r.present.total,
                },
                'admitted': <String, dynamic>{
                  'boys': r.admitted.boys,
                  'girls': r.admitted.girls,
                  'total': r.admitted.total,
                },
                'passRate': <String, dynamic>{
                  'boys': r.passRate.boys,
                  'girls': r.passRate.girls,
                  'total': r.passRate.total,
                },
                'failRate': <String, dynamic>{
                  'boys': r.failRate.boys,
                  'girls': r.failRate.girls,
                  'total': r.failRate.total,
                },
              })
          .toList(),
      'intervalRows': _intervalRows
          .map((_IntervalRow r) => <String, dynamic>{
                'subjectName': r.subjectName,
                'effectif': r.effectif,
                'intervals': r.intervals
                    .map((({String label, int count}) i) => <String, dynamic>{
                          'label': i.label,
                          'count': i.count,
                        })
                    .toList(),
              })
          .toList(),
      'bestRows': bestRows,
      'topN': _topN,
    };
    final String fileName = 'Stats_${_statsSubTab}_$_examFileTag.pdf';
    setState(() => _generating = true);
    await ExportService.runWithLoader(
      context,
      'Génération des statistiques PDF…',
      'Statistiques PDF générées.',
      () async {
        final Uint8List? bytes = await repo.statsPdf(examId, body);
        if (bytes == null || bytes.isEmpty) return false;
        return ExportService.shareBytes(
          bytes: bytes,
          fileName: fileName,
          text: 'Statistiques officielles — Academia Federis.',
        );
      },
    );
    if (mounted) setState(() => _generating = false);
  }

  // ── UI ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        const _FedBadge('Module analyse'),
        PatronatSectionHeader(
          title: 'Rapports et statistiques',
          subtitle:
              'Procès-verbaux, statistiques et bilan de la session, examen par examen — CEP, BEPC, Baccalauréat, CAP.',
        ),
        // ── Sélecteur de rapport (REPORT_TABS web) ──────────────────────────
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: <Widget>[
            _ReportTabButton(
              label: 'Procès-verbal',
              active: _reportTab == 'PV',
              onTap: () => setState(() => _reportTab = 'PV'),
            ),
            _ReportTabButton(
              label: 'Statistiques',
              active: _reportTab == 'STATS',
              onTap: () => setState(() => _reportTab = 'STATS'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_examsError != null) ...<Widget>[
          _FedBannerError(_examsError!),
          const SizedBox(height: 14),
        ],
        ..._body(),
      ],
    );
  }

  List<Widget> _body() {
    // Barre d'onglets par type + sélecteur de campagne (ExamScopeBar web).
    if (_examsLoading) {
      return <Widget>[_FedLoadingCard('Chargement des campagnes…')];
    }
    if (_visibleTypes.isEmpty) {
      return <Widget>[
        _FedEmptyCard(
            'Aucun examen — créez d\'abord une campagne dans le module Examens nationaux.'),
      ];
    }
    final FederisExam? selected = _selectedExam;
    return <Widget>[
      _FedTypeTabs(
        active: _activeType,
        visibleTypes: _visibleTypes,
        counts: _typeCounts,
        onSelect: _switchType,
      ),
      if (_examId != null) ...<Widget>[
        const SizedBox(height: 12),
        _campaignCard(selected),
        const SizedBox(height: 14),
        if (_reportTab == 'PV') ..._pvTab(),
        if (_reportTab == 'STATS') ..._statsTab(),
      ],
    ];
  }

  Widget _campaignCard(FederisExam? selected) {
    return _FedCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Campagne'.toUpperCase(),
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
              color: _kSlate400,
            ),
          ),
          const SizedBox(height: 8),
          if (_activeTypeExams.length > 1)
            DropdownButtonFormField<String>(
              value: _examId,
              isExpanded: true,
              onChanged: _selectExam,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: _kNavy,
              ),
              decoration: InputDecoration(
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 10),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: _kSlate200),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: _kNavy.withValues(alpha: 0.5)),
                ),
              ),
              items: <DropdownMenuItem<String>>[
                for (final FederisExam e in _activeTypeExams)
                  DropdownMenuItem<String>(
                    value: e.id,
                    child: Text(
                      '${e.label ?? e.examType} (${_examStatusLabel(e.status)})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            )
          else
            Text(
              selected?.label ?? '',
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: _kNavy,
              ),
            ),
          if (selected != null) ...<Widget>[
            const SizedBox(height: 10),
            _FedStatusChip(status: selected.status),
          ],
        ],
      ),
    );
  }

  // ═════════ Onglet « Procès-verbal » (FederisProcVerbalTab web) ═════════

  List<Widget> _pvTab() {
    return <Widget>[
      // Contrôles : classement + effectif (carte web).
      _FedCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Wrap(
              spacing: 18,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      'Classement'.toUpperCase(),
                      style: const TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                        color: _kSlate400,
                      ),
                    ),
                    const SizedBox(width: 8),
                    _FedMiniDropdown(
                      value: _sortMode,
                      items: const <(String, String)>[
                        ('merite', 'Ordre de mérite'),
                        ('alphabetique', 'Ordre alphabétique'),
                      ],
                      onChanged: (String v) => setState(() => _sortMode = v),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      'Top'.toUpperCase(),
                      style: const TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.4,
                        color: _kSlate400,
                      ),
                    ),
                    const SizedBox(width: 8),
                    _FedMiniDropdown(
                      value: '$_topN',
                      items: const <(String, String)>[
                        ('3', '3'),
                        ('5', '5'),
                        ('10', '10'),
                      ],
                      onChanged: (String v) =>
                          setState(() => _topN = int.parse(v)),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                _FedChip(
                  label: _regIsPrimary
                      ? 'Moyenne simple (modèle primaire)'
                      : 'Moyenne pondérée (coefficients)',
                ),
                _FedChip(
                  label: '${_students.length} candidats',
                  bg: const Color(0xFFEFF6FF),
                  fg: _kNavy,
                  borderColor: const Color(0xFFDBEAFE),
                  icon: Icons.groups,
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      // Erreur de chargement du registre.
      if (_regError != null) ...<Widget>[
        _FedBannerError(_regError!),
        const SizedBox(height: 12),
      ],
      // Chargement.
      if (_regLoading) _FedLoadingCard('Chargement du procès-verbal…'),
      // État vide (message EXACT web).
      if (!_regLoading &&
          _regError == null &&
          _students.isEmpty &&
          _examId != null)
        _FedEmptyCard(
            'Aucun candidat — le procès-verbal s\'alimentera dès l\'inscription des candidats.'),
      // Contenu.
      if (!_regLoading && _regError == null && _students.isNotEmpty) ...<Widget>[
        _pvMainTable(),
        const SizedBox(height: 14),
        _pvMiniTable(
          title: '$_topN premiers',
          headBg: const Color(0xFFECFDF5),
          headFg: const Color(0xFF065F46),
          icon: Icons.workspace_premium,
          rows: _topRows,
          scoreColor: _kEmerald700,
        ),
        const SizedBox(height: 14),
        _pvMiniTable(
          title: '$_topN derniers',
          headBg: const Color(0xFFFEF2F2),
          headFg: const Color(0xFF991B1B),
          icon: Icons.trending_down,
          rows: _bottomRows,
          scoreColor: _kRed600,
        ),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerRight,
          child: _FedGoldButton(
            label: _generating ? 'Génération…' : 'Générer PDF',
            busy: _generating,
            onPressed: _generating ? null : _generatePv,
          ),
        ),
      ],
    ];
  }

  List<double> _pvWidths() => <double>[
        78,
        150,
        for (final _RegSubject _ in _subjects) 58,
        56,
        44,
        64,
        46,
      ];

  double _rowWidth(List<double> widths, double minWidth) {
    double total = 0;
    for (final double w in widths) {
      total += w;
    }
    return total < minWidth ? minWidth : total;
  }

  Widget _pvMainTable() {
    final List<double> widths = _pvWidths();
    final double rowWidth = _rowWidth(widths, 640);
    final List<_PvRow> sorted = _sortedStudents;
    return _FedCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _FedCardHeader(
            title:
                'Procès-verbal — $_regExamName ($_regExamCode)',
            trailing: Text(
              _sortMode == 'merite'
                  ? 'Ordre de mérite'
                  : 'Ordre alphabétique',
              style: const TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.4,
                color: _kSlate400,
              ),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 384),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    // En-têtes (thead web).
                    _fxRow(rowWidth, <Widget>[
                      _fxHead(widths[0], 'Matricule',
                          alignment: Alignment.centerLeft),
                      _fxHead(widths[1], 'Nom et prénoms',
                          alignment: Alignment.centerLeft),
                      for (int i = 0; i < _subjects.length; i++)
                        _pvSubjectHead(widths[2 + i], _subjects[i]),
                      _fxHead(
                          widths[2 + _subjects.length], 'Total'),
                      _fxHead(widths[3 + _subjects.length], 'Coef'),
                      _fxHead(
                          widths[4 + _subjects.length], 'Moyenne'),
                      _fxHead(widths[5 + _subjects.length], 'Rang'),
                    ]),
                    // Lignes (zebra web).
                    for (int idx = 0; idx < sorted.length; idx++)
                      _pvRow(sorted[idx], idx, widths, rowWidth),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _pvSubjectHead(double width, _RegSubject s) {
    return Container(
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(
            _subjectAbbr(s.code, s.name),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 9.5,
              fontWeight: FontWeight.w900,
              color: _kSlate600,
            ),
          ),
          Text(
            'Coef ${_numStr(s.coefficient)}',
            style: const TextStyle(
              fontSize: 8.5,
              fontWeight: FontWeight.w600,
              color: _kSlate400,
            ),
          ),
        ],
      ),
    );
  }

  Widget _pvRow(
      _PvRow st, int idx, List<double> widths, double rowWidth) {
    final Color? bg = idx.isOdd ? _kSlate50 : null;
    final int subjStart = 2;
    final List<Widget> cells = <Widget>[
      _fxCell(widths[0],
          _fxText(st.matricule.isEmpty ? '—' : st.matricule, mono: true)),
      _fxCell(widths[1],
          _fxText(st.name, weight: FontWeight.w600, color: _kSlate800)),
      for (int i = 0; i < _subjects.length; i++)
        _fxCell(widths[subjStart + i],
            _pvScoreCell(st, _subjects[i]), alignment: Alignment.center),
      _fxCell(widths[2 + _subjects.length],
          _fxText(_two(st.total), weight: FontWeight.w700, color: _kSlate800),
          alignment: Alignment.center),
      _fxCell(widths[3 + _subjects.length],
          _fxText(_numStr(st.totalCoef),
              weight: FontWeight.w700, color: _kAmber700),
          alignment: Alignment.center),
      _fxCell(widths[4 + _subjects.length],
          _fxText(
            st.moyenne != null ? _two(st.moyenne) : '—',
            weight: FontWeight.w800,
            color: (st.moyenne ?? -1) >= 10
                ? _kEmerald700
                : _kRed600,
          ),
          alignment: Alignment.center),
      _fxCell(widths[5 + _subjects.length],
          _fxText(st.rang != null ? '${st.rang}' : '—',
              weight: FontWeight.w700, color: _kSlate600),
          alignment: Alignment.center),
    ];
    return _fxRow(rowWidth, cells, bg: bg);
  }

  Widget _pvScoreCell(_PvRow st, _RegSubject subj) {
    final num? score = st.subjectScores[subj.id];
    final bool absent = st.absents.contains(subj.id);
    if (score != null) {
      return _fxText(
        _two(score),
        weight: FontWeight.w700,
        color: score >= 10 ? _kSlate800 : _kRed600,
      );
    }
    if (absent) {
      return _fxText('ABS', size: 9.5, weight: FontWeight.w900, color: _kAmber600);
    }
    return _fxText('—', weight: FontWeight.w700, color: _kSlate300);
  }

  Widget _pvMiniTable({
    required String title,
    required Color headBg,
    required Color headFg,
    required IconData icon,
    required List<_PvRow> rows,
    required Color scoreColor,
  }) {
    const List<double> widths = <double>[86, 170, 66, 48];
    final double rowWidth = _rowWidth(widths, 0);
    return _FedCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: headBg,
              border: const Border(bottom: BorderSide(color: _kSlate100)),
            ),
            child: Row(
              children: <Widget>[
                Icon(icon, size: 14, color: headFg),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: headFg),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _fxRow(rowWidth, <Widget>[
                  _fxHead(widths[0], 'Matricule',
                      alignment: Alignment.centerLeft, color: _kSlate400),
                  _fxHead(widths[1], 'Nom',
                      alignment: Alignment.centerLeft, color: _kSlate400),
                  _fxHead(widths[2], 'Moyenne', color: _kSlate400),
                  _fxHead(widths[3], 'Rang', color: _kSlate400),
                ]),
                for (final _PvRow st in rows)
                  _fxRow(rowWidth, <Widget>[
                    _fxCell(widths[0],
                        _fxText(st.matricule.isEmpty ? '—' : st.matricule,
                            mono: true)),
                    _fxCell(widths[1],
                        _fxText(st.name, weight: FontWeight.w600, color: _kSlate800)),
                    _fxCell(widths[2],
                        _fxText(
                          st.moyenne != null ? _two(st.moyenne) : '—',
                          weight: FontWeight.w800,
                          color: scoreColor,
                        ),
                        alignment: Alignment.center),
                    _fxCell(widths[3],
                        _fxText(st.rang != null ? '${st.rang}' : '—',
                            weight: FontWeight.w700, color: _kSlate600),
                        alignment: Alignment.center),
                  ]),
                if (rows.isEmpty)
                  _fxRow(rowWidth, <Widget>[
                    Container(
                      width: rowWidth,
                      padding:
                          const EdgeInsets.symmetric(vertical: 18),
                      alignment: Alignment.center,
                      child: _fxText('Aucune donnée',
                          size: 10.5,
                          weight: FontWeight.w700,
                          color: _kSlate300),
                    ),
                  ]),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ═════════ Onglet « Statistiques » (FederisStatsTab web) ═════════

  Widget _underTabBar(List<Widget> tabs) {
    return Container(
      width: double.infinity,
      decoration: const Border(
          bottom: BorderSide(color: _kSlate200)),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: tabs),
      ),
    );
  }

  List<Widget> _statsTab() {
    final bool notes = _statsMainTab == 'notes';
    return <Widget>[
      // Onglets principaux (web : Statistiques des notes | des moyennes).
      _underTabBar(<Widget>[
        _FedUnderTab(
          label: 'Statistiques des notes',
          icon: Icons.bar_chart,
          active: notes,
          onTap: () => setState(() => _statsMainTab = 'notes'),
        ),
        _FedUnderTab(
          label: 'Statistiques des moyennes',
          icon: Icons.trending_up,
          active: !notes,
          onTap: () => setState(() => _statsMainTab = 'moyennes'),
        ),
      ]),
      const SizedBox(height: 10),
      // Sous-onglets (web : Taux de réussite | Intervalle | Meilleurs).
      _underTabBar(<Widget>[
        _FedUnderTab(
          label: 'Taux de réussite',
          icon: Icons.gps_fixed,
          small: true,
          active: _statsSubTab == 'taux-reussite',
          onTap: () => setState(() => _statsSubTab = 'taux-reussite'),
        ),
        _FedUnderTab(
          label: 'Intervalle',
          icon: Icons.bar_chart,
          small: true,
          active: _statsSubTab == 'intervalle',
          onTap: () => setState(() => _statsSubTab = 'intervalle'),
        ),
        _FedUnderTab(
          label: notes ? 'Meilleures notes' : 'Meilleures moyennes',
          icon: Icons.emoji_events,
          small: true,
          active: _statsSubTab == 'meilleurs',
          onTap: () => setState(() => _statsSubTab = 'meilleurs'),
        ),
      ]),
      const SizedBox(height: 12),
      // Sélecteur Top N (sous-onglet meilleurs).
      if (_statsSubTab == 'meilleurs' && _examId != null)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              'Top'.toUpperCase(),
              style: const TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.4,
                color: _kSlate400,
              ),
            ),
            const SizedBox(width: 8),
            _FedMiniDropdown(
              value: '$_topN',
              items: const <(String, String)>[
                ('3', '3'),
                ('5', '5'),
                ('10', '10'),
              ],
              onChanged: (String v) => setState(() => _topN = int.parse(v)),
            ),
          ],
        ),
      if (_statsSubTab == 'meilleurs' && _examId != null)
        const SizedBox(height: 12),
      // Erreur de chargement du registre.
      if (_regError != null) ...<Widget>[
        _FedBannerError(_regError!),
        const SizedBox(height: 12),
      ],
      // Chargement.
      if (_regLoading) _FedLoadingCard('Chargement des statistiques…'),
      // Contenu.
      if (!_regLoading && _regError == null) ...<Widget>[
        if (_statsSubTab == 'taux-reussite') ...<Widget>[
          _successTable(),
          const SizedBox(height: 14),
          _admittedChart(),
        ],
        if (_statsSubTab == 'intervalle') ...<Widget>[
          _intervalTable(),
          const SizedBox(height: 14),
        ],
        if (_statsSubTab == 'meilleurs') ...<Widget>[
          _bestTable(),
          const SizedBox(height: 14),
        ],
        Align(
          alignment: Alignment.centerRight,
          child: _FedGoldButton(
            label: _generating ? 'Génération…' : 'Générer PDF',
            busy: _generating,
            onPressed: _generating ? null : _generateStats,
          ),
        ),
      ],
    ];
  }

  /// Carte « Taux de réussite » — tableau matières × effectifs G/F/T.
  Widget _successTable() {
    final List<_SuccessRow> rows = _successRows;
    const double subjWidth = 116;
    const double cellWidth = 44;
    final double rowWidth =
        _rowWidth(<double>[subjWidth, for (int i = 0; i < 12; i++) cellWidth], 644);
    const List<String> groups = <String>[
      'Effectif présents',
      'Total admis',
      '% Réussite',
      '% Échec',
    ];
    return _FedCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _FedCardHeader(title: 'Taux de réussite — $_examLabel'),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 384),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    // En-tête ligne 1 : Matière + titres de groupes (rowSpan).
                    _fxRow(rowWidth, <Widget>[
                      Container(
                        width: subjWidth,
                        height: 40,
                        padding:
                            const EdgeInsets.symmetric(horizontal: 8),
                        alignment: Alignment.centerLeft,
                        child: _fxText('Matière',
                            size: 9.5,
                            weight: FontWeight.w900,
                            color: _kSlate500),
                      ),
                      for (final String g in groups)
                        Container(
                          width: cellWidth * 3,
                          height: 22,
                          alignment: Alignment.center,
                          child: _fxText(g,
                              size: 9,
                              weight: FontWeight.w900,
                              color: _kSlate500),
                        ),
                    ]),
                    // En-tête ligne 2 : G / F / T.
                    _fxRow(rowWidth, <Widget>[
                      const SizedBox(width: subjWidth, height: 18),
                      for (int g = 0; g < 4; g++)
                        for (final String l in const <String>['G', 'F', 'T'])
                          Container(
                            width: cellWidth,
                            height: 18,
                            alignment: Alignment.center,
                            child: _fxText(l,
                                size: 8.5,
                                weight: FontWeight.w900,
                                color: _kSlate400),
                          ),
                    ]),
                    // Corps.
                    for (int idx = 0; idx < rows.length; idx++)
                      _fxRow(rowWidth, <Widget>[
                        _fxCell(subjWidth,
                            _fxText(rows[idx].subjectName,
                                weight: FontWeight.w600,
                                color: _kSlate800)),
                        _fxCell(cellWidth,
                            _fxText('${rows[idx].present.boys.toInt()}'),
                            alignment: Alignment.center),
                        _fxCell(cellWidth,
                            _fxText('${rows[idx].present.girls.toInt()}'),
                            alignment: Alignment.center),
                        _fxCell(cellWidth,
                            _fxText('${rows[idx].present.total.toInt()}',
                                weight: FontWeight.w700),
                            alignment: Alignment.center),
                        _fxCell(cellWidth,
                            _fxText('${rows[idx].admitted.boys.toInt()}'),
                            alignment: Alignment.center),
                        _fxCell(cellWidth,
                            _fxText('${rows[idx].admitted.girls.toInt()}'),
                            alignment: Alignment.center),
                        _fxCell(cellWidth,
                            _fxText('${rows[idx].admitted.total.toInt()}',
                                weight: FontWeight.w700,
                                color: _kEmerald700),
                            alignment: Alignment.center),
                        _fxCell(cellWidth,
                            _fxText(_pct(rows[idx].passRate.boys)),
                            alignment: Alignment.center),
                        _fxCell(cellWidth,
                            _fxText(_pct(rows[idx].passRate.girls)),
                            alignment: Alignment.center),
                        _fxCell(cellWidth,
                            _fxText(_pct(rows[idx].passRate.total),
                                weight: FontWeight.w700,
                                color: _kEmerald700),
                            alignment: Alignment.center),
                        _fxCell(cellWidth,
                            _fxText(_pct(rows[idx].failRate.boys)),
                            alignment: Alignment.center),
                        _fxCell(cellWidth,
                            _fxText(_pct(rows[idx].failRate.girls)),
                            alignment: Alignment.center),
                        _fxCell(cellWidth,
                            _fxText(_pct(rows[idx].failRate.total),
                                weight: FontWeight.w700, color: _kRed600),
                            alignment: Alignment.center),
                      ], bg: idx.isOdd ? _kSlate50 : null),
                    if (rows.isEmpty)
                      Container(
                        width: rowWidth,
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        alignment: Alignment.center,
                        child: _fxText('Aucune donnée',
                            size: 10.5,
                            weight: FontWeight.w700,
                            color: _kSlate300),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Graphique — nombre d'admis par matière (barres web).
  Widget _admittedChart() {
    final List<_SuccessRow> rows = _successRows;
    num maxAdmitted = 1;
    for (final _SuccessRow r in rows) {
      if (r.admitted.total > maxAdmitted) maxAdmitted = r.admitted.total;
    }
    return _FedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Graphique — Nombre d\'admis par matière',
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1E3A8A),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            height: 176,
            decoration: const Border(
                bottom: BorderSide(color: _kSlate200)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                for (final _SuccessRow r in rows)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: <Widget>[
                          Text(
                            '${r.admitted.total.toInt()}',
                            style: const TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: _kSlate600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Container(
                            height: r.admitted.total <= 0
                                ? 4.0
                                : ((r.admitted.total / maxAdmitted) * 118)
                                    .clamp(4.0, 118.0)
                                    .toDouble(),
                            decoration: const BoxDecoration(
                              color: Color(0xFF3B82F6),
                              borderRadius: BorderRadius.vertical(
                                  top: Radius.circular(3)),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            r.subjectName.length > 8
                                ? '${r.subjectName.substring(0, 7)}…'
                                : r.subjectName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 8,
                              color: _kSlate500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Center(
            child: _fxText(
                'Ordonnée : nombre d\'admis · Abscisse : matières',
                size: 9.5,
                color: _kSlate400),
          ),
        ],
      ),
    );
  }

  /// Carte « Intervalle des notes / des moyennes ».
  Widget _intervalTable() {
    final List<_IntervalRow> rows = _intervalRows;
    final List<double> widths = <double>[
      116,
      56,
      60,
      for (final ({String label, num min, num max}) _ in _kIntervals) 56,
    ];
    final double rowWidth = _rowWidth(widths, 672);
    return _FedCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _FedCardHeader(
            title:
                '${_statsMainTab == 'notes' ? 'Intervalle des notes' : 'Intervalle des moyennes'} — $_examLabel',
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 384),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    _fxRow(rowWidth, <Widget>[
                      _fxHead(widths[0], 'Matière',
                          alignment: Alignment.centerLeft),
                      _fxHead(widths[1], 'Effectif'),
                      _fxHead(widths[2], 'Présents'),
                      for (int i = 0; i < _kIntervals.length; i++)
                        _fxHead(widths[3 + i], _kIntervals[i].label,
                            uppercase: false),
                    ]),
                    for (int idx = 0; idx < rows.length; idx++)
                      _fxRow(rowWidth, <Widget>[
                        _fxCell(widths[0],
                            _fxText(rows[idx].subjectName,
                                weight: FontWeight.w600,
                                color: _kSlate800)),
                        _fxCell(widths[1],
                            _fxText('${rows[idx].effectif}',
                                weight: FontWeight.w700),
                            alignment: Alignment.center),
                        _fxCell(widths[2],
                            _fxText('${rows[idx].effectif}'),
                            alignment: Alignment.center),
                        for (int i = 0; i < rows[idx].intervals.length; i++)
                          _fxCell(widths[3 + i],
                              _fxText(
                                '${rows[idx].intervals[i].count}',
                                weight: FontWeight.w600,
                                color: rows[idx].intervals[i].count > 0
                                    ? _kSlate800
                                    : _kSlate300,
                              ),
                              alignment: Alignment.center),
                      ], bg: idx.isOdd ? _kSlate50 : null),
                    if (rows.isEmpty)
                      Container(
                        width: rowWidth,
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        alignment: Alignment.center,
                        child: _fxText('Aucune donnée',
                            size: 10.5,
                            weight: FontWeight.w700,
                            color: _kSlate300),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Carte « Meilleures notes / Meilleures moyennes — Top N ».
  Widget _bestTable() {
    final bool notes = _statsMainTab == 'notes';
    final List<_BestRow> rows = notes
        ? _bestNotesRows.take(_topN).toList()
        : _studentAverages
            .take(_topN)
            .map((_AvgRow s) => _BestRow(
                  matricule: s.matricule,
                  name: s.name,
                  school: s.school,
                  score: s.moyenne ?? 0,
                  appreciation: _appreciationFor(s.moyenne),
                ))
            .toList();
    final int totalRows = notes
        ? _bestNotesRows.length
        : _studentAverages.length;
    final List<double> widths = <double>[88, 150, 130, 62, 108];
    final double rowWidth = _rowWidth(widths, 0);
    return _FedCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _FedCardHeader(
            title:
                '${notes ? 'Meilleures notes' : 'Meilleures moyennes'} — Top $_topN',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(Icons.filter_alt,
                    size: 12, color: _kSlate400),
                const SizedBox(width: 4),
                Text(
                  _examLabel.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.4,
                    color: _kSlate400,
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _fxRow(rowWidth, <Widget>[
                  _fxHead(widths[0], 'Matricule',
                      alignment: Alignment.centerLeft),
                  _fxHead(widths[1], 'Nom',
                      alignment: Alignment.centerLeft),
                  _fxHead(widths[2], 'École',
                      alignment: Alignment.centerLeft),
                  _fxHead(widths[3], notes ? 'Note' : 'Moyenne'),
                  _fxHead(widths[4], 'Appréciation'),
                ]),
                for (final _BestRow r in rows)
                  _fxRow(rowWidth, <Widget>[
                    _fxCell(widths[0],
                        _fxText(r.matricule.isEmpty ? '—' : r.matricule,
                            mono: true)),
                    _fxCell(widths[1],
                        _fxText(r.name,
                            weight: FontWeight.w600, color: _kSlate800)),
                    _fxCell(widths[2], _fxText(r.school)),
                    _fxCell(widths[3],
                        _fxText(_two(r.score),
                            weight: FontWeight.w800,
                            color: _kEmerald700),
                        alignment: Alignment.center),
                    _fxCell(widths[4], _fxText(r.appreciation),
                        alignment: Alignment.center),
                  ]),
                if (totalRows == 0)
                  _fxRow(rowWidth, <Widget>[
                    Container(
                      width: rowWidth,
                      padding:
                          const EdgeInsets.symmetric(vertical: 20),
                      alignment: Alignment.center,
                      child: _fxText('Aucune donnée',
                          size: 10.5,
                          weight: FontWeight.w700,
                          color: _kSlate300),
                    ),
                  ]),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 2. PATRONAT ARCHIVES SECTION
//    ⇔ FederisArchivesPage.tsx (dossiers par année + détail module par module)
// ═══════════════════════════════════════════════════════════════════════════

class PatronatArchivesSection extends ConsumerStatefulWidget {
  const PatronatArchivesSection({super.key});

  @override
  ConsumerState<PatronatArchivesSection> createState() =>
      _PatronatArchivesSectionState();
}

class _PatronatArchivesSectionState
    extends ConsumerState<PatronatArchivesSection> {
  PatronatRepository? _repo;
  List<ArchiveYear> _folders = const <ArchiveYear>[];
  bool _loading = true;
  String? _error;

  _ArchDetail? _detail;
  bool _detailLoading = false;
  String? _detailError;
  String? _downloading; // clé '{examId}-{kind}' (boutons Documents web)

  PatronatRepository get repo =>
      _repo ??= PatronatRepository(ref.read(apiClientProvider).dio);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final List<ArchiveYear> folders = await repo.archives();
      if (!mounted) return;
      setState(() {
        _folders = folders;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Impossible de charger les archives.';
      });
    }
  }

  Future<void> _openYear(String yearId) async {
    setState(() {
      _detailLoading = true;
      _detailError = null;
      _detail = null;
    });
    try {
      final Map<String, dynamic>? d = await repo.archiveYear(yearId);
      if (!mounted) return;
      if (d == null) {
        setState(() {
          _detailLoading = false;
          _detailError = 'Impossible d’ouvrir ce dossier.';
        });
        return;
      }
      setState(() {
        _detail = _ArchDetail.fromJson(d);
        _detailLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _detailLoading = false;
        _detailError = 'Impossible d’ouvrir ce dossier.';
      });
    }
  }

  void _closeDetail() {
    setState(() {
      _detail = null;
      _detailError = null;
    });
  }

  /// Téléchargement d'un export officiel Excel (blob → partage) — mêmes
  /// endpoints et mêmes noms de fichiers que le web : {code}-{kind}.xlsx.
  Future<void> _downloadExport(
      String examId, String kind, String fileName) async {
    final String key = '$examId-$kind';
    setState(() => _downloading = key);
    await ExportService.runWithLoader(
      context,
      'Génération du classeur Excel…',
      'Classeur Excel généré.',
      () async {
        final Uint8List? bytes = await repo.excelExport(examId, kind);
        if (bytes == null || bytes.isEmpty) return false;
        return ExportService.shareBytes(
          bytes: bytes,
          fileName: fileName,
          text: 'Liste officielle — Academia Federis.',
        );
      },
    );
    if (mounted) setState(() => _downloading = null);
  }

  @override
  Widget build(BuildContext context) {
    // Vue détail d'une année (miroir web : if (detail || detailLoading || detailError)).
    if (_detail != null || _detailLoading || _detailError != null) {
      return _detailView();
    }
    return _foldersView();
  }

  // ── Vue dossiers d'années ─────────────────────────────────────────────────

  Widget _foldersView() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        const _FedBadge('Analyse rétrospective'),
        const SizedBox(height: 4),
        _FedCard(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E40AF),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.account_balance,
                        size: 20, color: Colors.white),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'Archives',
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF1E3A8A),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Text(
                'Toutes les données des années scolaires passées, organisées en dossiers. Ouvrez une année pour retrouver module par module ses écoles, matières, examens, centres, candidats, épreuves, notes, délibérations — et télécharger les documents officiels. Les modules actifs n\'affichent, eux, que l\'année courante.',
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: _kSlate500,
                    height: 1.5),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_error != null) ...<Widget>[
          _FedBannerError(_error!),
          const SizedBox(height: 14),
        ],
        if (_loading) ...<Widget>[
          for (int i = 0; i < 3; i++) ...<Widget>[
            _FedCard(
              padding: EdgeInsets.zero,
              child: Container(
                height: 132,
                decoration: BoxDecoration(
                  color: _kSlate100,
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
            const SizedBox(height: 14),
          ],
        ] else if (_folders.isEmpty)
          _FedEmptyCard(
            'Aucune année archivable pour l\'instant — les dossiers apparaîtront ici dès la première campagne d\'examens enregistrée',
            icon: Icons.account_balance,
          )
        else ...<Widget>[
          for (final ArchiveYear folder in _folders) ...<Widget>[
            _folderTile(folder),
            const SizedBox(height: 14),
          ],
        ],
      ],
    );
  }

  /// folder.label.replace('Année scolaire', '').trim() || folder.label (web).
  String _yearLabel(String label) {
    final String cleaned = label.replaceAll('Année scolaire', '').trim();
    return cleaned.isNotEmpty ? cleaned : label;
  }

  Widget _folderTile(ArchiveYear folder) {
    return _FedCard(
      padding: EdgeInsets.zero,
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _openYear(folder.id),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: _kSlate200,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.account_balance,
                          size: 20, color: _kSlate500),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            _yearLabel(folder.label),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF1E3A8A),
                            ),
                          ),
                          if (folder.closedAt != null)
                            Text(
                              'Clôturée le ${_fmtDateFr(folder.closedAt)}',
                              style: const TextStyle(
                                  fontSize: 10.5, color: _kSlate400),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                // Compteurs du dossier (Examens / Candidats exposés par le
                // modèle mobile ArchiveYear).
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _folderCount('Examens', folder.examsCount),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child:
                          _folderCount('Candidats', folder.candidatesCount),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: <Widget>[
                    const Text(
                      'Ouvrir le dossier',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF1E40AF),
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.chevron_right,
                        size: 14, color: Color(0xFF1E40AF)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _folderCount(String label, int value) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: _kSlate50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _kSlate100),
      ),
      child: Column(
        children: <Widget>[
          Text(
            _fmtInt(value),
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1E3A8A),
            ),
          ),
          Text(
            label.toUpperCase(),
            style: const TextStyle(
              fontSize: 8.5,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4,
              color: _kSlate400,
            ),
          ),
        ],
      ),
    );
  }

  // ── Vue détail d'une année ────────────────────────────────────────────────

  Widget _detailView() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: <Widget>[
        // Retour vers les dossiers (web : « Tous les dossiers d'archives »).
        InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: _closeDetail,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: const <Widget>[
                Icon(Icons.chevron_left,
                    size: 18, color: Color(0xFF1E40AF)),
                SizedBox(width: 2),
                Text(
                  'Tous les dossiers d\'archives',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF1E40AF),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (_detailLoading)
          _FedCard(
            padding: EdgeInsets.zero,
            child: Container(
              height: 150,
              decoration: BoxDecoration(
                color: _kSlate100,
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        if (_detailError != null) ...<Widget>[
          _FedBannerError(_detailError!),
          const SizedBox(height: 14),
        ],
        if (_detail != null) ..._detailBody(_detail!),
      ],
    );
  }

  List<Widget> _detailBody(_ArchDetail detail) {
    return <Widget>[
      // En-tête du dossier.
      _FedCard(
        padding: const EdgeInsets.all(20),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: _kNavy,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const Icon(Icons.account_balance,
                  size: 24, color: kFederisGold500),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Wrap(
                    spacing: 10,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      Text(
                        detail.year.label,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1E3A8A),
                        ),
                      ),
                      _FedChip(
                        label: detail.year.isCurrent
                            ? 'Année courante'
                            : 'Année archivée',
                        bg: detail.year.isCurrent
                            ? const Color(0xFFDBEAFE)
                            : _kSlate100,
                        fg: detail.year.isCurrent
                            ? const Color(0xFF1E40AF)
                            : _kSlate600,
                        borderColor: Colors.transparent,
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '${_fmtDateFr(detail.year.startDate)} → ${_fmtDateFr(detail.year.endDate)} · Consultation en lecture seule${detail.isNational ? ' · réseau national (tous les départements)' : ''}',
                    style: const TextStyle(
                        fontSize: 11.5, color: _kSlate500),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      // Tuiles de compteurs par module.
      _countTiles(detail.counts),
      const SizedBox(height: 14),
      // Examens nationaux de l'année (+ exports Excel officiels).
      _examsCard(detail),
      const SizedBox(height: 14),
      // Matières / Écoles rattachées / Épreuves et documents.
      _archiveListCard(
        title: 'Matières',
        subtitle: '${detail.subjects.length} matière(s) au programme',
        emptyText: 'Aucune matière.',
        children: <Widget>[
          for (final _ArchSubject s in detail.subjects)
            _listRow(
              left: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _fxText(s.name,
                      size: 12.5, weight: FontWeight.w500, color: _kSlate800),
                  Text(
                    '${s.examType}${s.series != null && s.series!.isNotEmpty ? ' · ${s.series}' : ''}',
                    style: const TextStyle(
                        fontSize: 10.5, color: _kSlate400),
                  ),
                ],
              ),
              right: Text(
                'coef. ${s.coefficient ?? '—'}',
                style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  color: _kSlate400,
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 14),
      _archiveListCard(
        title: 'Écoles rattachées',
        subtitle:
            '${detail.schools.length} école(s) — ${detail.schools.where((_ArchSchool s) => s.status == 'JOINED').length} validée(s)',
        emptyText: 'Aucune école rattachée.',
        children: <Widget>[
          for (final _ArchSchool s in detail.schools)
            _listRow(
              left: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _fxText(s.name,
                      size: 12.5,
                      weight: FontWeight.w500,
                      color: _kSlate800,
                      maxLines: 1),
                  Text(
                    s.department?.display ?? '—',
                    style: const TextStyle(
                        fontSize: 10.5, color: _kSlate400),
                  ),
                ],
              ),
              right: Text(
                '${s.candidatesCount} cand.',
                style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  color: _kSlate400,
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 14),
      _archiveListCard(
        title: 'Épreuves et documents',
        subtitle: '${detail.papers.length} épreuve(s) constituée(s)',
        emptyText: 'Aucune épreuve.',
        children: <Widget>[
          for (final _ArchPaper p in detail.papers)
            _listRow(
              left: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  _fxText(p.title,
                      size: 12.5,
                      weight: FontWeight.w500,
                      color: _kSlate800,
                      maxLines: 1),
                  Text(
                    '${p.subject ?? p.examCategory} · ${_fmtDateFr(p.updatedAt)}',
                    style: const TextStyle(
                        fontSize: 10.5, color: _kSlate400),
                  ),
                ],
              ),
              right: p.status == 'LOCKED'
                  ? Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: const Color(0xFFFDE68A)),
                      ),
                      child: const Text(
                        'Verrouillée',
                        style: TextStyle(
                          fontSize: 8.5,
                          fontWeight: FontWeight.w800,
                          color: _kAmber700,
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
        ],
      ),
    ];
  }

  Widget _countTiles(_ArchCounts c) {
    final List<Widget> tiles = <Widget>[
      _FedCountTile(
          icon: Icons.assignment,
          label: 'Examens',
          value: '${c.exams}'),
      _FedCountTile(
          icon: Icons.people,
          label: 'Candidats',
          value: _fmtInt(c.candidates)),
      _FedCountTile(
          icon: Icons.location_city,
          label: 'Centres',
          value: '${c.centers}'),
      _FedCountTile(
          icon: Icons.menu_book,
          label: 'Matières',
          value: '${c.subjects}'),
      _FedCountTile(
          icon: Icons.school,
          label: 'Écoles',
          value: '${c.schools}'),
      _FedCountTile(
          icon: Icons.description,
          label: 'Épreuves',
          value: '${c.papers}'),
      _FedCountTile(
          icon: Icons.grade,
          label: 'Notes saisies',
          value: _fmtInt(c.results)),
      _FedCountTile(
          icon: Icons.supervisor_account,
          label: 'Surveillants',
          value: '${c.supervisors}'),
    ];
    return Column(
      children: <Widget>[
        for (int i = 0; i < tiles.length; i += 2)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: <Widget>[
                Expanded(child: tiles[i]),
                const SizedBox(width: 10),
                Expanded(
                  child: i + 1 < tiles.length
                      ? tiles[i + 1]
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _examsCard(_ArchDetail detail) {
    return _FedCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _FedCardHeader(
            title: 'Examens nationaux',
            hint: 'Téléchargez les listes et rapports officiels par examen',
          ),
          if (detail.exams.isEmpty)
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 30),
              child: Center(
                child: _fxText('Aucun examen cette année-là.',
                    size: 12.5, color: _kSlate400),
              ),
            )
          else
            for (final _ArchExam exam in detail.exams) _archExamRow(detail, exam),
        ],
      ),
    );
  }

  Widget _archExamRow(_ArchDetail detail, _ArchExam exam) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: _kSlate100)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Text(
                  exam.name,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF1E3A8A),
                  ),
                ),
              ),
              _FedStatusChip(status: exam.status),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${exam.code} · ${_fmtDateFr(exam.startDate)}',
            style: const TextStyle(fontSize: 10.5, color: _kSlate400),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              _FedChip(label: exam.examType),
              if (detail.isNational)
                _FedChip(label: exam.department?.display ?? '—'),
              _FedChip(
                label: '${_fmtInt(exam.centersCount)} centres',
                bg: Colors.white,
                borderColor: _kSlate200,
              ),
              _FedChip(
                label: '${_fmtInt(exam.candidatesCount)} candidats',
                bg: Colors.white,
                borderColor: _kSlate200,
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Délibération (badge + résumé — miroir colonne web).
          if (exam.deliberation != null) ...<Widget>[
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: exam.deliberation!.status == 'PUBLISHED'
                        ? const Color(0xFFD1FAE5)
                        : _kSlate100,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    exam.deliberation!.status == 'PUBLISHED'
                        ? 'Publiée'
                        : exam.deliberation!.status,
                    style: TextStyle(
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      color: exam.deliberation!.status == 'PUBLISHED'
                          ? const Color(0xFF065F46)
                          : _kSlate600,
                    ),
                  ),
                ),
                Text(
                  '${exam.deliberation!.passedCount} admis · ${exam.deliberation!.failedCount} refusés · ${exam.deliberation!.successRate.round()}% de réussite',
                  style: const TextStyle(
                      fontSize: 10.5, color: _kSlate500),
                ),
              ],
            ),
          ] else
            _fxText('—', size: 11, color: _kSlate300),
          const SizedBox(height: 12),
          // Documents — exports Excel officiels (mêmes 3 kinds que le web).
          Text(
            'Documents'.toUpperCase(),
            style: const TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
              color: _kSlate400,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              _docButton(exam, 'candidats', 'Candidats'),
              _docButton(exam, 'centres', 'Centres'),
              _docButton(exam, 'surveillants', 'Surveillants'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _docButton(_ArchExam exam, String kind, String label) {
    final String key = '${exam.id}-$kind';
    final bool busy = _downloading == key;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: busy ? null : () => _downloadExport(exam.id, kind, '${exam.code}-$kind.xlsx'),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFFBFDBFE)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (busy) ...<Widget>[
                const SizedBox(
                  width: 10,
                  height: 10,
                  child: CircularProgressIndicator(strokeWidth: 1.6),
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF1E40AF),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Section liste à défilement plafonné (max-h-72 overflow-y-auto web).
  Widget _archiveListCard({
    required String title,
    required String subtitle,
    required String emptyText,
    required List<Widget> children,
  }) {
    return _FedCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF1E3A8A),
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style:
                      const TextStyle(fontSize: 10.5, color: _kSlate400),
                ),
              ],
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 288),
            child: SingleChildScrollView(
              child: children.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 18),
                      child: _fxText(emptyText,
                          size: 12.5, color: _kSlate400),
                    )
                  : Column(
                      children: <Widget>[
                        for (final Widget row in children) row,
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _listRow({required Widget left, required Widget right}) {
    return Container(
      padding:
          const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0xFFF8FAFC))),
      ),
      child: Row(
        children: <Widget>[
          Expanded(child: left),
          const SizedBox(width: 10),
          right,
        ],
      ),
    );
  }
}
