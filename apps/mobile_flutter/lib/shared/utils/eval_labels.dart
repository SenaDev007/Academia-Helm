// ═══════════════════════════════════════════════════════════════════════════
// EVAL LABELS — Attribution du MOIS des évaluations (miroir web
// src/lib/evaluation-labels.ts — règle promoteur 2026-12-18)
//
// ⭐ MOIS PAR LA DATE DE FIN : une évaluation prévue pour le mois de
//   novembre peut DÉMARRER à la fin du mois d'octobre (ex : 30 octobre →
//   2 novembre). Le mois attribué à l'évaluation est celui de sa DATE DE
//   FIN (endDate), pas celui de la date de début (evaluationDate = date de
//   démarrage enregistrée par le formulaire).
//
// ⭐ INTELLIGENCE ANTI-COLLISION : au sein d'un scope (classe × période),
//   deux évaluations MENSUELLES de la même famille ne peuvent pas porter le
//   même mois — si la 1re évaluation du trimestre est celle d'octobre, la
//   2e (même terminant en octobre) ne peut qu'être celle de novembre :
//   elle est poussée au mois suivant. Familles :
//     • EM  : EM1, EM2, EM3, EM4, EC, EP (maternelle/primaire)
//     • INT : INT1, INT2, IE1, IE2 (secondaire)
//     • DS  : DS1, DS2 (secondaire)
//     • EN  : FIRST_CA/FCA, SECOND_CA/SCA, EXAM/EXAMINATION (piste EN)
// ═══════════════════════════════════════════════════════════════════════════

/// Entrée minimale pour la résolution des mois : code du type + dates de
/// l'évaluation (endDate prioritaire — voir règle ci-dessus).
class EvalMonthInput {
  const EvalMonthInput({
    required this.code,
    this.name,
    this.endDate,
    this.evaluationDate,
    this.startDate,
  });

  final String? code;
  final String? name;
  final String? endDate;
  final String? evaluationDate;
  final String? startDate;
}

const List<String> kEvalMonthsFr = <String>[
  'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
  'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
];

const List<String> kEvalMonthsEn = <String>[
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

/// Date EFFECTIVE d'une évaluation : endDate (date de fin) en priorité,
/// sinon evaluationDate (date de démarrage), sinon startDate.
DateTime? evalEffectiveDateOf({
  String? endDate,
  String? evaluationDate,
  String? startDate,
}) {
  final String raw = (endDate ?? '').isNotEmpty
      ? endDate!
      : ((evaluationDate ?? '').isNotEmpty
          ? evaluationDate!
          : (startDate ?? ''));
  if (raw.isEmpty) return null;
  return DateTime.tryParse(raw);
}

/// « mois de novembre 2026 » / « mois d'octobre 2026 » (contraction devant
/// voyelle) — « November 2026 » en anglais.
String evalMonthLabelOf(DateTime d, {bool isEn = false}) {
  if (isEn) return '${kEvalMonthsEn[d.month - 1]} ${d.year}';
  final String mois = kEvalMonthsFr[d.month - 1];
  const String voyelles = 'aàâeéèêëiîïoôuûùyh';
  final String contraction =
      voyelles.contains(mois[0]) ? "d'$mois" : 'de $mois';
  return 'mois $contraction ${d.year}';
}

// ─── Familles d'évaluations mensuelles (anti-collision de mois) ─────────────

const List<MapEntry<String, List<String>>> _kEvalFamilies = <MapEntry<String, List<String>>>[
  MapEntry('EM', <String>['EM1', 'EM2', 'EM3', 'EM4', 'EC', 'EP']),
  MapEntry('INT', <String>['INT1', 'INT2', 'IE1', 'IE2']),
  MapEntry('DS', <String>['DS1', 'DS2']),
  MapEntry('EN', <String>['FIRST_CA', 'FCA', 'SECOND_CA', 'SCA', 'EXAM', 'EXAMINATION']),
];

/// Index code → (famille, position canonique dans la famille).
final Map<String, MapEntry<String, int>> _kFamilyIndex = <String, MapEntry<String, int>>{
  for (final MapEntry<String, List<String>> f in _kEvalFamilies)
    for (int i = 0; i < f.value.length; i++)
      f.value[i]: MapEntry<String, int>(f.key, i),
};

/// Résout les mois PAR CODE (MAJUSCULES) pour un scope (classe × période) :
///   1. chaque code reçoit le mois le plus fréquent de ses dates effectives
///      (date de FIN prioritaire) ;
///   2. dans chaque famille, les codes triés chronologiquement (puis par
///      ordre canonique EM1 < EM2 < EC < EP…) se voient attribuer des mois
///      STRICTEMENT croissants — collision ⇒ pousse au mois suivant
///      (gère le passage décembre → janvier).
Map<String, DateTime> resolveEvalMonthsByCode(List<EvalMonthInput> evals) {
  final Map<String, Map<String, int>> countsByCode = <String, Map<String, int>>{};
  for (final EvalMonthInput ev in evals) {
    final String code = (ev.code ?? '').toUpperCase().trim();
    if (code.isEmpty) continue;
    final DateTime? d = evalEffectiveDateOf(
      endDate: ev.endDate,
      evaluationDate: ev.evaluationDate,
      startDate: ev.startDate,
    );
    if (d == null) continue;
    final String mk =
        '${d.year}-${d.month.toString().padLeft(2, '0')}';
    countsByCode.putIfAbsent(code, () => <String, int>{});
    countsByCode[code]![mk] = (countsByCode[code]![mk] ?? 0) + 1;
  }

  DateTime? monthOf(String code) {
    final Map<String, int>? counts = countsByCode[code];
    if (counts == null || counts.isEmpty) return null;
    String bestKey = '';
    int bestCount = -1;
    for (final MapEntry<String, int> e in counts.entries) {
      // Égalité → le mois le plus ANCIEN l'emporte (clé 'YYYY-MM' paddée =
      // ordre lexicographique = ordre chronologique).
      if (e.value > bestCount ||
          (e.value == bestCount &&
              bestKey.isNotEmpty &&
              e.key.compareTo(bestKey) < 0)) {
        bestKey = e.key;
        bestCount = e.value;
      }
    }
    final List<String> parts = bestKey.split('-');
    if (parts.length < 2) return null;
    return DateTime(int.parse(parts[0]), int.parse(parts[1]), 1);
  }

  final Map<String, DateTime> out = <String, DateTime>{};
  final Map<String, List<String>> byFamily = <String, List<String>>{};
  for (final String code in countsByCode.keys) {
    final MapEntry<String, int>? fam = _kFamilyIndex[code];
    if (fam == null) {
      final DateTime? m = monthOf(code);
      if (m != null) out[code] = m;
      continue;
    }
    byFamily.putIfAbsent(fam.key, () => <String>[]).add(code);
  }
  for (final List<String> codes in byFamily.values) {
    final List<MapEntry<String, DateTime>> withMonth = <MapEntry<String, DateTime>>[
      for (final String code in codes)
        if (monthOf(code) != null) MapEntry<String, DateTime>(code, monthOf(code)!),
    ]..sort((MapEntry<String, DateTime> a, MapEntry<String, DateTime> b) {
        final int byDate = a.value.compareTo(b.value);
        if (byDate != 0) return byDate;
        return (_kFamilyIndex[a.key]?.value ?? 99) - (_kFamilyIndex[b.key]?.value ?? 99);
      });
    DateTime? prev;
    for (final MapEntry<String, DateTime> e in withMonth) {
      DateTime assigned = e.value;
      if (prev != null && assigned.compareTo(prev) <= 0) {
        // Collision avec le mois de la précédente évaluation de la famille
        // → pousse au mois suivant (décembre → janvier inclus).
        assigned = DateTime(prev.year, prev.month + 1, 1);
      }
      out[e.key] = assigned;
      prev = assigned;
    }
  }
  return out;
}

/// Map code → libellé enrichi « Nom complet – mois de novembre 2026 » pour
/// un scope (classe × période) : les mois sont résolus ENSEMBLE avec la
/// règle anti-collision familiale — la 2e évaluation d'un trimestre ne peut
/// pas porter le mois de la 1re.
Map<String, String> buildEvalLabelsForScope(List<EvalMonthInput> evals, {bool isEn = false}) {
  final Map<String, DateTime> months = resolveEvalMonthsByCode(evals);
  final Map<String, String> namesByCode = <String, String>{};
  for (final EvalMonthInput ev in evals) {
    final String code = (ev.code ?? '').toUpperCase().trim();
    if (code.isEmpty) continue;
    final String n = (ev.name ?? '').trim();
    if (!namesByCode.containsKey(code) && n.isNotEmpty) {
      namesByCode[code] = n;
    }
  }
  final Map<String, String> out = <String, String>{};
  for (final MapEntry<String, String> e in namesByCode.entries) {
    final DateTime? month = months[e.key];
    out[e.key] = month == null
        ? e.value
        : '${e.value} – ${evalMonthLabelOf(month, isEn: isEn)}';
  }
  return out;
}
