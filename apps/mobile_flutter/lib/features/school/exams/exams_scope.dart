import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_controller.dart';
import '../../../core/auth/user_scope.dart';
import '../../../core/storage/session_store.dart';
import '../../../core/theme/helm_palette.dart';

// ═══════════════════════════════════════════════════════════════════════════
// PORTÉE DU MODULE EXAMENS — transposition Flutter du layout web
// `src/app/app/exams/layout.tsx` + `level-isolation.ts` + `exam-anglophone-config.ts`.
//
// ⭐ EXIGENCE PROMOTEUR (2026-12-12) : « Lorsqu'on clique sur le module examen
//    et notes, la première page qui s'affiche demande d'abord de sélectionner
//    le niveau scolaire… ensuite seulement on atterrit au tableau de bord » —
//    miroir EXACT du flux web :
//      1. Sélection du niveau scolaire (UNE SEULE FOIS, cartes FR + miroirs EN) ;
//      2. La piste linguistique est DÉDUITE du niveau (NURSERY/PRIMARY → EN,
//         MATERNELLE/PRIMAIRE/SECONDAIRE → FR) — jamais choisie manuellement ;
//      3. Tous les onglets partagent la MÊME portée (ExamScopeContext web) ;
//      4. Les données sont STRICTEMENT isolées par niveau + piste
//         (schoolLevelId + language sur chaque requête, filtre client
//         matchesLevelLanguage / filterClassesForLevel).
//
//    Persistance : SessionStore (miroir sessionStorage web « exams_selected_level »).
//    Seul un clic explicite sur « Changer de niveau » réinitialise la portée —
//    l'utilisateur n'est JAMAIS ramené au sélecteur involontairement.
// ═══════════════════════════════════════════════════════════════════════════

// ─── Modèle de portée (miroir interface ExamScope web) ───────────────────────

class ExamScope {
  /// Code du niveau sélectionné (MATERNELLE / NURSERY / PRIMAIRE / PRIMARY /
  /// SECONDAIRE) — équivalent du paramètre ?level= du web.
  final String levelCode;

  /// UUID school_levels du niveau (filtrage classes / requêtes API).
  final String levelId;

  /// Piste linguistique DÉDUITE du niveau : 'FR' | 'EN'.
  final String language;

  /// Libellé du niveau tel que renvoyé par GET /school-levels.
  final String levelLabel;

  const ExamScope({
    required this.levelCode,
    required this.levelId,
    required this.language,
    required this.levelLabel,
  });

  bool get isEN => language == 'EN';
  bool get isMaternelle => levelCode == 'MATERNELLE';
  bool get isPrimaire => levelCode == 'PRIMAIRE';
  bool get isSecondaire => levelCode == 'SECONDAIRE';

  ExamScope copyWith({String? levelLabel}) => ExamScope(
        levelCode: levelCode,
        levelId: levelId,
        language: language,
        levelLabel: levelLabel ?? this.levelLabel,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'levelCode': levelCode,
        'levelId': levelId,
        'language': language,
        'levelLabel': levelLabel,
      };

  static ExamScope? fromJson(dynamic json) {
    if (json is! Map) return null;
    final String code = '${json['levelCode'] ?? ''}';
    final String id = '${json['levelId'] ?? ''}';
    if (code.isEmpty || id.isEmpty) return null;
    return ExamScope(
      levelCode: code,
      levelId: id,
      language: '${json['language'] ?? languageForLevel(code)}',
      levelLabel: '${json['levelLabel'] ?? code}',
    );
  }
}

// ─── Déduction de la piste linguistique (miroir languageForLevel web) ────────

/// Niveaux anglophones (miroirs EN) — web ENGLISH_LEVEL_CODES.
const List<String> kEnglishLevelCodes = <String>['NURSERY', 'PRIMARY'];

String languageForLevel(String? levelCode) {
  if (levelCode == null || levelCode.isEmpty) return 'FR';
  return kEnglishLevelCodes.contains(levelCode.toUpperCase()) ? 'EN' : 'FR';
}

// ─── Isolation linguistique stricte (miroir level-isolation.ts) ──────────────

/// Règle d'isolation linguistique d'une entité (classe, matière…) :
///   • item.language présent → égalité stricte avec la piste ;
///   • academicTrack.code présent → égalité stricte ;
///   • non marqué = structure FR historique → visible UNIQUEMENT en vue FR.
/// (miroir EXACT de matchesLevelLanguage web — plus AUCUN repli « tout
/// afficher » qui mélangeait les données FR / EN.)
bool matchesLevelLanguage(Map<String, dynamic> item, String? language) {
  if (language == null || language.isEmpty) return true;
  final String itemLang = '${item['language'] ?? ''}'.toUpperCase();
  if (itemLang.isNotEmpty) return itemLang == language;
  final dynamic track = item['academicTrack'];
  final String trackCode = track is Map
      ? '${track['code'] ?? ''}'.toUpperCase()
      : '${item['academicTrackCode'] ?? ''}'.toUpperCase();
  if (trackCode.isNotEmpty) return trackCode == language;
  return language == 'FR';
}

/// Filtre une liste de classes pour le niveau + piste sélectionnés
/// (miroir EXACT de filterClassesForLevel web) :
///   1. classes du niveau (schoolLevelId OU schoolLevel.id) ;
///   2. filtrage strict par langue ;
///   3. règle miroir : piste EN (Nursery/Primary) SANS aucune classe EN
///      marquée → les classes FR du niveau sont affichées comme miroirs
///      (mêmes élèves, nom traduit via translateClassName).
List<Map<String, dynamic>> filterClassesForLevel(
  List<Map<String, dynamic>> allClasses,
  String? schoolLevelUuid,
  String? language,
) {
  if (schoolLevelUuid == null || schoolLevelUuid.isEmpty) return const <Map<String, dynamic>>[];
  final List<Map<String, dynamic>> levelClasses = allClasses
      .where((Map<String, dynamic> c) =>
          '${c['schoolLevelId'] ?? ''}' == schoolLevelUuid ||
          (c['schoolLevel'] is Map && '${(c['schoolLevel'] as Map)['id'] ?? ''}' == schoolLevelUuid))
      .toList();
  if (language == null || language.isEmpty) return levelClasses;

  final List<Map<String, dynamic>> langClasses = levelClasses
      .where((Map<String, dynamic> c) => matchesLevelLanguage(c, language))
      .toList();

  // Règle miroir web : EN sans classe marquée → toutes les classes du niveau.
  if (langClasses.isEmpty && language == 'EN') {
    return levelClasses
        .map((Map<String, dynamic> c) => <String, dynamic>{...c, '_isMirrorEN': true})
        .toList();
  }
  return langClasses;
}

// ─── Traduction des noms de classes / périodes (miroir web) ──────────────────

/// Miroir CLASS_NAME_EN web (`lib/pedagogy/class-name-en.ts`) :
/// Maternelle 1 → Nursery 1, CI → Primary 1, etc.
const Map<String, String> kClassNameEN = <String, String>{
  'Maternelle 1': 'Nursery 1',
  'Maternelle 2': 'Nursery 2',
  'Maternelle': 'Nursery',
  'Maternelle 3': 'Nursery 3',
  'CI': 'Primary 1',
  'CP': 'Primary 2',
  'CE1': 'Primary 3',
  'CE2': 'Primary 4',
  'CM1': 'Primary 5',
  'CM2': 'Primary 6',
};

String translateClassName(String? name) {
  if (name == null || name.isEmpty) return '';
  final String? exact = kClassNameEN[name];
  if (exact != null) return exact;
  for (final MapEntry<String, String> e in kClassNameEN.entries) {
    if (name.toLowerCase() == e.key.toLowerCase()) return e.value;
  }
  return name;
}

/// Miroir translatePeriodName web : Trimestre 1 → First Term (piste EN).
String translatePeriodName(String? name, String? language) {
  if (name == null) return '';
  if (language != 'EN') return name;
  final String lower = name.toLowerCase();
  if (lower.contains('trimestre 1') ||
      lower.contains('1er trimestre') ||
      lower == 't1') {
    return 'First Term';
  }
  if (lower.contains('trimestre 2') ||
      lower.contains('2ème trimestre') ||
      lower == 't2') {
    return 'Second Term';
  }
  if (lower.contains('trimestre 3') ||
      lower.contains('3ème trimestre') ||
      lower == 't3') {
    return 'Third Term';
  }
  if (lower.contains('premier trimestre')) return 'First Term';
  if (lower.contains('deuxième trimestre')) return 'Second Term';
  if (lower.contains('troisième trimestre')) return 'Third Term';
  return name;
}

/// Libellé COMPLET d'un type d'évaluation (miroir evalTypeFullName web) :
/// affiche le nom, fin du code brut [EM1] sur les cartes.
String evalTypeFullName(String? code, String? name) {
  final String c = (code ?? '').trim();
  final String n = (name ?? '').trim();
  if (n.isNotEmpty && (c.isEmpty || n.toUpperCase() == c.toUpperCase())) return n;
  if (n.isNotEmpty) return n;
  return c;
}

// ─── Ordre pédagogique des classes (miroir PEDAGOGICAL_ORDER web) ────────────

const List<String> kPedagogicalOrder = <String>[
  'CI', 'CP', 'CE1', 'CE2', 'CM1', 'CM2', '6E', '5E', '4E', '3E', '2NDE', '1ERE', 'TERM',
];

int classOrderIndex(String? name) {
  final String upper = (name ?? '').toUpperCase().trim();
  for (int i = 0; i < kPedagogicalOrder.length; i++) {
    if (upper.startsWith(kPedagogicalOrder[i])) return i;
  }
  return kPedagogicalOrder.length;
}

/// Tri pédagogique d'une liste de classes (nom → index → localeCompare).
void sortClassesPedagogically(List<Map<String, dynamic>> classes, {bool isEN = false}) {
  classes.sort((Map<String, dynamic> a, Map<String, dynamic> b) {
    final String nameA = isEN
        ? translateClassName('${a['name'] ?? a['code'] ?? ''}')
        : '${a['name'] ?? a['code'] ?? ''}';
    final String nameB = isEN
        ? translateClassName('${b['name'] ?? b['code'] ?? ''}')
        : '${b['name'] ?? b['code'] ?? ''}';
    final int idxA = classOrderIndex(nameA);
    final int idxB = classOrderIndex(nameB);
    if (idxA != idxB) return idxA - idxB;
    return nameA.toLowerCase().compareTo(nameB.toLowerCase());
  });
}

/// Nom d'affichage d'une classe selon la piste (EN → nom traduit).
String classNameForScope(Map<String, dynamic> cls, {bool isEN = false}) {
  final String raw = '${cls['name'] ?? cls['code'] ?? 'Classe'}';
  return isEN ? translateClassName(raw) : raw;
}

// ─── Métadonnées d'affichage du sélecteur (miroir LEVEL_* web) ───────────────

class ExamLevelOption {
  final String id; // UUID education_levels (comme le web SchoolLevel.id)
  final String schoolLevelId; // UUID school_levels (filtrage classes)
  final String code;
  final String label;
  final bool isActive;

  const ExamLevelOption({
    required this.id,
    required this.schoolLevelId,
    required this.code,
    required this.label,
    required this.isActive,
  });

  /// Ordre d'affichage pédagogique (miroir LEVEL_DISPLAY_ORDER web) :
  /// miroirs EN juste après leur niveau FR.
  int get sortIndex {
    const List<String> order = <String>[
      'MATERNELLE', 'NURSERY', 'PRIMAIRE', 'PRIMARY', 'SECONDAIRE',
    ];
    final int idx = order.indexOf(code.toUpperCase());
    return idx == -1 ? order.length : idx;
  }

  /// Icône du niveau (miroir LEVEL_ICONS web : Baby / School / GraduationCap).
  IconData get icon {
    switch (code.toUpperCase()) {
      case 'MATERNELLE':
      case 'NURSERY':
        return Icons.child_care;
      case 'PRIMAIRE':
      case 'PRIMARY':
        return Icons.school;
      case 'SECONDAIRE':
        return Icons.school_outlined;
      default:
        return Icons.school;
    }
  }

  /// Dégradé du niveau (miroir LEVEL_COLORS web).
  List<Color> get gradient {
    switch (code.toUpperCase()) {
      case 'MATERNELLE':
        return const <Color>[Color(0xFFEC4899), Color(0xFFF43F5E)];
      case 'NURSERY':
        return const <Color>[Color(0xFFF472B6), Color(0xFFFB7185)];
      case 'PRIMAIRE':
        return const <Color>[Color(0xFF3B82F6), Color(0xFF06B6D4)];
      case 'PRIMARY':
        return const <Color>[Color(0xFF60A5FA), Color(0xFF22D3EE)];
      case 'SECONDAIRE':
        return const <Color>[Color(0xFF8B5CF6), Color(0xFFA855F7)];
      default:
        return const <Color>[Color(0xFF64748B), Color(0xFF475569)];
    }
  }

  /// Description du système d'évaluation (miroir LEVEL_DESCRIPTIONS web),
  /// dans la langue DU NIVEAU.
  String get description {
    switch (code.toUpperCase()) {
      case 'MATERNELLE':
        return 'Évaluation qualitative (TS / S / PS)';
      case 'PRIMAIRE':
        return 'Évaluation quantitative /20 — coefficient 1';
      case 'SECONDAIRE':
        return 'Évaluation quantitative /20 — coefficient variable';
      case 'NURSERY':
      case 'PRIMARY':
        return 'First CA /20 + Second CA /20 + Exam /60 — term total /100 per subject';
      default:
        return languageForLevel(code) == 'EN' ? 'Assessment system' : "Système d'évaluation";
    }
  }

  bool get isEN => languageForLevel(code) == 'EN';

  /// Piste du niveau ('FR' | 'EN') — pour les libellés de la carte.
  String get language => languageForLevel(code);
}

// ─── État global de la portée ────────────────────────────────────────────────

class ExamScopeState {
  final bool loadingLevels;
  final List<ExamLevelOption> levels;
  final ExamScope? scope;
  final String? error;

  const ExamScopeState({
    this.loadingLevels = false,
    this.levels = const <ExamLevelOption>[],
    this.scope,
    this.error,
  });

  ExamScopeState copyWith({
    bool? loadingLevels,
    List<ExamLevelOption>? levels,
    ExamScope? scope,
    bool clearScope = false,
    String? error,
    bool clearError = false,
  }) =>
      ExamScopeState(
        loadingLevels: loadingLevels ?? this.loadingLevels,
        levels: levels ?? this.levels,
        scope: clearScope ? null : (scope ?? this.scope),
        error: clearError ? null : (error ?? this.error),
      );
}

/// Contrôleur de portée — miroir ExamLayoutInner web :
///  • charge GET /school-levels (niveaux actifs, tri pédagogique) ;
///  • restaure la sélection persistée au démarrage (sessionStorage web) ;
///  • sélection → persistance immédiate + déduction de la piste ;
///  • « Changer de niveau » → efface la sélection (seul retour au sélecteur).
class ExamScopeController extends StateNotifier<ExamScopeState> {
  final Ref ref;

  ExamScopeController(this.ref) : super(const ExamScopeState()) {
    _bootstrap();
  }

  static const String _kScopeKey = kExamsScopeKey; // clé partagée (purge déconnexion)

  Future<void> _bootstrap() async {
    // 1. Restauration persistée (miroir auto-restoration web).
    try {
      final SessionStore store = ref.read(sessionStoreProvider);
      final String? raw = await store.instanceRead(_kScopeKey);
      final ExamScope? saved = ExamScope.fromJson(raw != null ? _decode(raw) : null);
      if (saved != null) {
        state = state.copyWith(scope: saved);
      }
    } catch (_) {
      // session illisible → le sélecteur s'affiche normalement
    }
    // 2. Chargement des niveaux (pour le libellé + le sélecteur).
    await loadLevels();
    // 3. Compléter le libellé du niveau restauré depuis la liste fraîche.
    final ExamScope? cur = state.scope;
    if (cur != null) {
      String label = cur.levelLabel;
      for (final ExamLevelOption l in state.levels) {
        if (l.code.toUpperCase() == cur.levelCode.toUpperCase()) {
          label = l.label;
          break;
        }
      }
      if (label != cur.levelLabel) {
        final ExamScope patched = cur.copyWith(levelLabel: label);
        state = state.copyWith(scope: patched);
      }
      // 4. ⭐ RESTRICTION DE PÉRIMÈTRE : une portée persistée HORS du
      //    périmètre du compte (sélection faite avant l'application de cette
      //    règle, ou périmètre du compte changé) est EFFACÉE — l'utilisateur
      //    repart du sélecteur limité à SES niveaux.
      final UserScope? us = ref.read(userScopeProvider);
      if (us != null && us.resolved && !us.allLevels) {
        final bool inScope = state.levels.any((ExamLevelOption l) =>
            l.code.toUpperCase() == cur.levelCode.toUpperCase() &&
            _inUserScope(us, l));
        if (!inScope) await clearScope();
      }
    }
  }

  dynamic _decode(String raw) {
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  /// GET /school-levels — mêmes données que useSchoolLevelsQuery web.
  /// ⭐ FIX 2026-12-14 — RESTRICTION DE PÉRIMÈTRE (retour direction :
  /// « le secrétaire/secrétaire comptable au secondaire ne doit PAS voir les
  /// données maternel/primaire, et inversement ») — parité web
  /// SchoolLevelContext l.199-205 : quand le périmètre du compte ne couvre
  /// pas TOUS les niveaux (UserScope.allLevels == false), la liste proposée
  /// est LIMITÉE aux niveaux du périmètre (levelIds ou levelCodes). Un
  /// secrétariat secondaire ne peut même plus sélectionner Maternelle/
  /// Primaire — toutes les requêtes partant avec schoolLevelId, l'isolation
  /// des données est garantie de bout en bout.
  bool _inUserScope(UserScope us, ExamLevelOption l) =>
      us.levelIds.contains(l.schoolLevelId) ||
      us.levelIds.contains(l.id) ||
      us.levelCodes.contains(l.code);

  Future<void> loadLevels() async {
    state = state.copyWith(loadingLevels: true, clearError: true);
    try {
      final Dio dio = ref.read(apiClientProvider).dio;
      final dynamic data = (await dio.get<dynamic>('/school-levels')).data;
      final List<dynamic> rows =
          data is List ? data : (data is Map ? (data['items'] ?? data['data'] ?? const <dynamic>[]) as List : const <dynamic>[]);
      final List<ExamLevelOption> levels = <ExamLevelOption>[];
      for (final dynamic r in rows) {
        if (r is! Map) continue;
        final String code = '${r['code'] ?? r['levelCode'] ?? ''}'.toUpperCase().trim();
        final String id = '${r['id'] ?? ''}';
        if (code.isEmpty || id.isEmpty) continue;
        if (code == 'ALL') continue; // miroir web : id !== 'ALL'
        if (r['isActive'] == false) continue; // miroir web : isActive only
        levels.add(ExamLevelOption(
          id: id,
          schoolLevelId: '${r['schoolLevelId'] ?? id}',
          code: code,
          label: '${r['name'] ?? r['label'] ?? code}',
          isActive: true,
        ));
      }
      // ⭐ RESTRICTION DE PÉRIMÈTRE (cf. doc ci-dessus).
      final UserScope? us = ref.read(userScopeProvider);
      List<ExamLevelOption> allowed = levels;
      if (us != null && us.resolved && !us.allLevels) {
        allowed = levels
            .where((ExamLevelOption l) => _inUserScope(us, l))
            .toList();
        if (allowed.isEmpty) {
          state = state.copyWith(
            loadingLevels: false,
            levels: const <ExamLevelOption>[],
            error: 'Aucun niveau scolaire dans votre périmètre '
                '(${us.levelCodes.join(', ')}) — contactez l\u2019administration.',
          );
          return;
        }
      }
      allowed.sort((ExamLevelOption a, ExamLevelOption b) {
        final int cmp = a.sortIndex - b.sortIndex;
        if (cmp != 0) return cmp;
        return a.label.toLowerCase().compareTo(b.label.toLowerCase());
      });
      state = state.copyWith(loadingLevels: false, levels: allowed);
    } catch (e) {
      state = state.copyWith(
        loadingLevels: false,
        error: 'Impossible de charger les niveaux scolaires — vérifiez la connexion.',
      );
    }
  }

  /// Sélection d'un niveau → persistance + piste déduite (miroir
  /// handleLevelSelect web : writeSessionLevel + navigation ?level=&lang=).
  Future<void> selectLevel(ExamLevelOption level) async {
    final ExamScope scope = ExamScope(
      levelCode: level.code,
      levelId: level.schoolLevelId,
      language: languageForLevel(level.code),
      levelLabel: level.label,
    );
    state = state.copyWith(scope: scope, clearError: true);
    try {
      await ref
          .read(sessionStoreProvider)
          .instanceWrite(_kScopeKey, _encode(scope.toJson()));
    } catch (_) {/* persistance best-effort */}
  }

  /// « Changer de niveau » (miroir handleChangeLevel web) — SEUL retour au
  /// sélecteur, efface la sélection persistée.
  Future<void> clearScope() async {
    state = state.copyWith(clearScope: true);
    try {
      await ref.read(sessionStoreProvider).instanceDelete(_kScopeKey);
    } catch (_) {}
  }

  String _encode(Map<String, dynamic> json) => jsonEncode(json);
}

// ─── Providers ───────────────────────────────────────────────────────────────

final StateNotifierProvider<ExamScopeController, ExamScopeState>
    examScopeProvider = StateNotifierProvider<ExamScopeController, ExamScopeState>(
        (Ref ref) => ExamScopeController(ref));

/// Portée courante (null = sélecteur de niveau à afficher).
ExamScope? examScopeOf(WidgetRef ref) => ref.watch(examScopeProvider).scope;

// ═══════════════════════════════════════════════════════════════════════════
// LABELS FR / EN — miroir getLabels() web (`exam-anglophone-config.ts`).
// La langue SUIT le niveau sélectionné : NURSERY/PRIMARY → interface EN.
// ═══════════════════════════════════════════════════════════════════════════

const Map<String, String> kExamLabelsFR = <String, String>{
  'dashboard': 'Tableau de bord',
  'evaluations': 'Évaluations',
  'grades': 'Saisie des notes',
  'validation': 'Validation',
  'unlockRequests': 'Déverrouillage',
  'retakes': 'Rattrapage',
  'registre': 'Registre des notes',
  'termRecap': 'Récapitulatif trimestriel',
  'bulletins': 'Bulletins',
  'educmasterImport': 'Importation Educmaster',
  'distinction': 'Distinction',
  'procVerbal': 'Procès-verbal',
  'promotion': 'Promotion & Redoublement',
  'analytics': 'Statistiques',
  'nationalExams': 'Examens nationaux',
  'audit': 'Audit',
  'settings': 'Paramètres',
  // hiérarchie Trimestre → Classe → Évaluations
  'periodsTitle': 'Trimestres',
  'periodsSubtitle': 'Choisissez un trimestre pour voir les classes et leurs évaluations programmées.',
  'backToPeriods': 'Retour aux trimestres',
  'classesLabel': 'classe(s)',
  'evaluationsLabel': 'évaluation(s)',
  'noClassesInPeriod': 'Aucune classe avec évaluations programmées pour ce trimestre.',
  'byClassTitle': 'Évaluations par classe',
  'byClassSubtitle': 'Choisissez une classe pour voir ses évaluations programmées (matières, trimestre, statuts).',
  'studentsLabel': 'élèves',
  'sessionsLabel': 'session(s)',
  'subjectsAssigned': 'matière(s) dans Pédagogie',
  'backToClasses': 'Toutes les classes',
  'classDetailSessions': 'session(s) d\u2019évaluation',
  'typesForTerm': 'Type(s) programmé(s)',
  'noSessionsForTerm': 'Aucune évaluation programmée pour ce trimestre.',
  'configureSubjectsFirst': 'Aucune matière affectée à cette classe — configurez d\u2019abord Pédagogie > Matières & Programmes.',
  'newEvaluation': 'Nouvelle évaluation',
  'allStatuses': 'Tous les statuts',
  'searchPlaceholder': 'Rechercher par titre, classe, matière...',
  'noEvaluations': 'Aucune évaluation programmée',
  'noEvaluationsHint': 'Cliquez sur « Nouvelle évaluation » pour planifier la première.',
  'active': 'En cours',
  'closed': 'Clôturé',
  'draft': 'Brouillon',
  'planned': 'Planifiée',
  'openForGrading': 'Validée par enseignant',
  'submitted': 'Soumise au directeur',
  'validated': 'Validée',
  'locked': 'Verrouillée',
  'cancelled': 'Annulée',
  'open': 'Ouvrir pour saisie',
  'submit': 'Soumettre',
  'validate': 'Valider',
  'edit': 'Modifier',
  'delete': 'Supprimer',
  'cancel': 'Annuler',
  'selectLevel': 'Sélectionnez le niveau scolaire pour accéder au module',
  'moduleExams': 'Module Examens',
  'levelHint': 'Chaque niveau s\u2019ouvre directement dans son système linguistique — francophone (FR) ou anglophone (EN)',
  'loadingLevels': 'Chargement des niveaux scolaires...',
  'activeLevel': 'Niveau actif :',
  'system': 'Système :',
  'changeLevel': 'Changer de niveau',
  'francophone': 'Francophone',
  'anglophone': 'Anglophone',
  'select': 'Sélectionner',
  // saisie des notes
  'gradingMode': 'Mode de saisie :',
  'gradingModeMaternelle': 'Qualitatif (TS / S / PS) — Évaluation maternelle',
  'gradingModePrimaire': 'Quantitatif (/20) avec CM + CP — Évaluation primaire',
  'gradingModeSecondaire': 'Quantitatif (/20) — Évaluation secondaire',
  'noPeriodsConfigured': 'Aucun trimestre configuré',
  'noPeriodsHint': 'Créez les trimestres dans Paramètres de l\u2019année académique.',
};

const Map<String, String> kExamLabelsEN = <String, String>{
  'dashboard': 'Dashboard',
  'evaluations': 'Assessments',
  'grades': 'Grading',
  'validation': 'Validation',
  'unlockRequests': 'Unlock Requests',
  'retakes': 'Retake',
  'registre': 'Grades Register',
  'termRecap': 'Termly Recap',
  'bulletins': 'Report Cards',
  'educmasterImport': 'EduMaster Import',
  'distinction': 'Distinction',
  'procVerbal': 'Proceedings',
  'promotion': 'Promotion',
  'analytics': 'Statistics',
  'nationalExams': 'National Exams',
  'audit': 'Audit',
  'settings': 'Settings',
  'periodsTitle': 'Terms',
  'periodsSubtitle': 'Select a term to see the classes with programmed assessments.',
  'backToPeriods': 'Back to terms',
  'classesLabel': 'class(es)',
  'evaluationsLabel': 'assessment(s)',
  'noClassesInPeriod': 'No class with programmed assessments for this term.',
  'byClassTitle': 'Assessments by Class',
  'byClassSubtitle': 'Select a class to see its programmed assessments (subjects, terms, statuses).',
  'studentsLabel': 'students',
  'sessionsLabel': 'session(s)',
  'subjectsAssigned': 'subject(s) in Pedagogy',
  'backToClasses': 'All classes',
  'classDetailSessions': 'assessment session(s)',
  'typesForTerm': 'Type(s) programmed',
  'noSessionsForTerm': 'No assessment programmed for this term.',
  'configureSubjectsFirst': 'No subjects assigned to this class — configure Pedagogy > Subjects & Programs first.',
  'newEvaluation': 'New Assessment',
  'allStatuses': 'All statuses',
  'searchPlaceholder': 'Search by title, class, subject...',
  'noEvaluations': 'No assessment scheduled',
  'noEvaluationsHint': 'Click on "New Assessment" to schedule the first one.',
  'active': 'Active',
  'closed': 'Closed',
  'draft': 'Draft',
  'planned': 'Planned',
  'openForGrading': 'Validated by teacher',
  'submitted': 'Submitted to Director',
  'validated': 'Validated',
  'locked': 'Locked',
  'cancelled': 'Cancelled',
  'open': 'Open for grading',
  'submit': 'Submit',
  'validate': 'Validate',
  'edit': 'Update',
  'delete': 'Delete',
  'cancel': 'Cancel',
  'selectLevel': 'Select the school level to access the module',
  'moduleExams': 'Exams Module',
  'levelHint': 'Each level opens directly in its language system — French (FR) or English (EN)',
  'loadingLevels': 'Loading school levels...',
  'activeLevel': 'Active level:',
  'system': 'System:',
  'changeLevel': 'Change level',
  'francophone': 'Francophone',
  'anglophone': 'Anglophone',
  'select': 'Select',
  'gradingMode': 'Grading mode:',
  'gradingModeMaternelle': 'Qualitative (TS / S / PS) — Nursery assessment',
  'gradingModePrimaire': 'Quantitative (/20) with CM + CP — Primary assessment',
  'gradingModeSecondaire': 'Quantitative (/20) — Secondary assessment',
  'noPeriodsConfigured': 'No term configured',
  'noPeriodsHint': 'Create terms in the Academic Year Settings.',
};

/// Labels dans la langue de la piste (miroir getLabels web).
Map<String, String> examLabels(String? language) =>
    language == 'EN' ? kExamLabelsEN : kExamLabelsFR;

// ═══════════════════════════════════════════════════════════════════════════
// WIDGETS PARTAGÉS DE PORTÉE — ScopeBar (bandeau niveau actif) du web.
// ═══════════════════════════════════════════════════════════════════════════

/// Bandeau de portée affiché en haut de TOUTES les pages du module
/// (miroir ScopeBar web) : « Niveau actif : [X] · Système : [FR/EN] ·
/// Changer de niveau ».
class ExamScopeBar extends ConsumerWidget {
  const ExamScopeBar({super.key, required this.onChangeLevel});

  final VoidCallback onChangeLevel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ExamScope? scope = ref.watch(examScopeProvider).scope;
    if (scope == null) return const SizedBox.shrink();
    final Map<String, String> L = examLabels(scope.language);
    final bool isEN = scope.isEN;
    return Padding(
      // ⭐ Demande direction (2026-12-14) : ramener la zone des onglets le
      //    plus haut possible, juste sous le header de l'application —
      //    bandeau de portée compact (une ligne).
      //    ⭐ 2026-12-16 (retour promoteur : « la section niveau actif est
      //    trop collée au header, le poste secrétaire comptable chevauche »)
      //    : respiration 2 → 10 sous le header (le chevauchement venait du
      //    header qui débordait — corrigé dans school_shell — mais le
      //    bandeau garde maintenant un espacement propre quel que soit l'UI).
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          gradient: const LinearGradient(colors: <Color>[Color(0xFFEFF6FF), Color(0xFFEEF2FF)]),
          border: Border.all(color: const Color(0xFFBFDBFE)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
              Text(
                '${L['activeLevel']} ',
                style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF1E3A8A),
                  letterSpacing: 0.4,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF2563EB),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  scope.levelLabel,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ]),
            Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
              Text(
                '${L['system']} ',
                style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFF1E3A8A),
                  letterSpacing: 0.4,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: isEN ? const Color(0xFF4F46E5) : HelmPalette.navy700,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  isEN ? L['anglophone']! : L['francophone']!,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ]),
            const SizedBox(width: 2),
            GestureDetector(
              onTap: onChangeLevel,
              child: Text(
                L['changeLevel']!,
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF2563EB),
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// SÉLECTEUR DE NIVEAU — ÉTAPE 1 du module (miroir LevelSelector web) :
// cartes plein écran (icône + dégradé + badge linguistique + description),
// ordre pédagogique MATERNELLE → NURSERY → PRIMAIRE → PRIMARY → SECONDAIRE.
// ═══════════════════════════════════════════════════════════════════════════

class ExamLevelSelector extends ConsumerWidget {
  const ExamLevelSelector({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ExamScopeState st = ref.watch(examScopeProvider);
    final bool hasLevels = st.levels.isNotEmpty;
    // Langue du sélecteur : FR par défaut (avant tout choix, miroir web).
    final Map<String, String> L = examLabels(null);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 32),
      children: <Widget>[
        Text(
          L['moduleExams']!,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w900,
            color: Color(0xFF111827),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          L['selectLevel']!,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 12.5, color: Color(0xFF6B7280)),
        ),
        const SizedBox(height: 4),
        Text(
          L['levelHint']!,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 10.5, color: Color(0xFF9CA3AF)),
        ),
        const SizedBox(height: 20),
        if (st.loadingLevels && !hasLevels) ...<Widget>[
          const Center(child: CircularProgressIndicator(strokeWidth: 2.4)),
          const SizedBox(height: 12),
          Text(
            L['loadingLevels']!,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
          ),
        ] else if (st.error != null && !hasLevels) ...<Widget>[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFFECACA)),
            ),
            child: Column(
              children: <Widget>[
                const Icon(Icons.cloud_off_outlined, size: 30, color: Color(0xFFEF4444)),
                const SizedBox(height: 8),
                Text(
                  st.error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, color: Color(0xFF475569)),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () => ref.read(examScopeProvider.notifier).loadLevels(),
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Réessayer'),
                ),
              ],
            ),
          ),
        ] else if (hasLevels) ...<Widget>[
          if (st.error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                st.error!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, color: Color(0xFFB45309)),
              ),
            ),
          LayoutBuilder(
            builder: (BuildContext context, BoxConstraints c) {
              final int crossAxisCount =
                  c.maxWidth >= 720 ? 3 : (c.maxWidth >= 500 ? 2 : 1);
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: crossAxisCount,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: crossAxisCount == 1 ? 2.4 : 1.9,
                ),
                itemCount: st.levels.length,
                itemBuilder: (BuildContext context, int i) =>
                    _LevelCard(level: st.levels[i]),
              );
            },
          ),
        ] else ...<Widget>[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: HelmPalette.borderLight),
            ),
            child: const Text(
              'Aucun niveau scolaire actif — configurez la structure de l\u2019école dans Paramètres → Structure.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: Color(0xFF475569)),
            ),
          ),
        ],
      ],
    );
  }
}

class _LevelCard extends ConsumerWidget {
  const _LevelCard({required this.level});

  final ExamLevelOption level;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool isEN = level.isEN;
    final Map<String, String> L = examLabels(level.language);
    final List<Color> g = level.gradient;
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      elevation: 0,
      child: InkWell(
        onTap: () => ref.read(examScopeProvider.notifier).selectLevel(level),
        borderRadius: BorderRadius.circular(18),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE5E7EB), width: 2),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  height: 5,
                  decoration: BoxDecoration(gradient: LinearGradient(colors: g)),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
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
                              gradient: LinearGradient(colors: g),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Icon(level.icon, size: 22, color: Colors.white),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: isEN ? const Color(0xFFEEF2FF) : const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: isEN ? const Color(0xFFC7D2FE) : const Color(0xFFBFDBFE),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                _FlagIcon(code: isEN ? 'GB' : 'FR'),
                                const SizedBox(width: 4),
                                Text(
                                  isEN ? L['anglophone']! : L['francophone']!,
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w900,
                                    color: isEN ? const Color(0xFF4338CA) : const Color(0xFF1D4ED8),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        level.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF111827),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Expanded(
                        child: Text(
                          level.description,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 10,
                            height: 1.35,
                            color: Color(0xFF6B7280),
                          ),
                        ),
                      ),
                      Row(
                        children: <Widget>[
                          Text(
                            L['select']!,
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFF2563EB),
                            ),
                          ),
                          const Icon(Icons.chevron_right, size: 15, color: Color(0xFF2563EB)),
                        ],
                      ),
                    ],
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

/// Petit drapeau FR/GB dessiné (miroir FlagIcon web — 3 bandes).
class _FlagIcon extends StatelessWidget {
  const _FlagIcon({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final bool gb = code == 'GB';
    return Container(
      width: 16,
      height: 11,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: Colors.black26, width: 0.5),
      ),
      child: gb
          ? SizedBox.expand(
              // ⭐ FIX (EXAMS-A) : CustomPaint sans enfant se cale sur la
              //    taille demandée — SizedBox.expand garantit le remplissage
              //    du rectangle 16×11 (aucune marge vide).
              child: CustomPaint(painter: _GbFlagPainter()),
            )
          : Row(
              // ⭐ FIX (EXAMS-B, 2026-12-14) : le drapeau FRANÇAIS a trois
              //    bandes VERTICALES (bleu | blanc | rouge, gauche→droite,
              //    miroir FlagIcon web flag-icon.tsx l.47-55). L'ancien
              //    Column empilait les bandes à l'HORIZONTALE → rendu type
              //    drapeau russe/blank — « ce n'est pas le drapeau français »
              //    (retour direction). « stretch » force chaque bande à
              //    occuper toute la hauteur du drapeau.
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: const <Widget>[
                Expanded(child: ColoredBox(color: Color(0xFF0055A4))),
                Expanded(child: ColoredBox(color: Colors.white)),
                Expanded(child: ColoredBox(color: Color(0xFFEF4135))),
              ],
            ),
    );
  }
}

class _GbFlagPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final Paint p = Paint();
    // fond bleu
    p.color = const Color(0xFF012169);
    canvas.drawRect(Offset.zero & size, p);
    // croix blanche
    p.color = Colors.white;
    final double sw = size.height * 0.22;
    canvas.drawRect(Offset(size.width / 2 - sw / 2, 0) & Size(sw, size.height), p);
    canvas.drawRect(Offset(0, size.height / 2 - sw / 2) & Size(size.width, sw), p);
    // croix rouge
    p.color = const Color(0xFFC8102E);
    final double rw = size.height * 0.12;
    canvas.drawRect(Offset(size.width / 2 - rw / 2, 0) & Size(rw, size.height), p);
    canvas.drawRect(Offset(0, size.height / 2 - rw / 2) & Size(size.width, rw), p);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
