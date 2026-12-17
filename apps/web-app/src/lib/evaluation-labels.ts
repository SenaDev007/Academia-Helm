/**
 * ============================================================================
 * EVALUATION LABELS — Libellés complets des types d'évaluation (2026-11-24)
 * ============================================================================
 *
 * ⭐ Exigence promoteur (2026-11-24) : « Au lieu d'afficher EM1, on affiche
 *   "Évaluation mensuelle 1 – mois d'octobre 2026". L'évaluation est déjà
 *   programmée, la date est donnée, donc on récupère le mois. »
 *
 * Partout (interface comme PDF) :
 *   - Maternelle/Primaire FR : EM1/EM2/EC/EP
 *   - Secondaire FR : INT1/INT2 (IE1/IE2) + DS1/DS2
 *   - Piste EN : FIRST_CA (FCA) / SECOND_CA (SCA) / EXAM (EXAMINATION)
 *
 * ⭐⭐ EXIGENCE PROMOTEUR (2026-12-18) — MOIS PAR LA DATE DE FIN :
 *   une évaluation prévue pour le mois de novembre peut DÉMARRER à la fin
 *   du mois d'octobre (ex : 30 octobre → 2 novembre). Le mois attribué à
 *   l'évaluation est donc le mois de sa DATE DE FIN (endDate), pas celui de
 *   la date de début (evaluationDate = date de démarrage dans le formulaire).
 *
 * ⭐⭐ INTELLIGENCE ANTI-COLLISION (2026-12-18) : au sein d'un scope
 *   (classe × période), deux évaluations MENSUELLES de la même famille ne
 *   peuvent pas porter le même mois — si la 1re évaluation du trimestre est
 *   celle d'octobre, la 2e ne peut qu'être celle de novembre (elle est
 *   « poussée » au mois suivant). Familles :
 *     • EM  : EM1, EM2, EM3, EM4, EC, EP (maternelle/primaire — séquence
 *             mensuelle du trimestre)
 *     • INT : INT1, INT2, IE1, IE2 (secondaire)
 *     • DS  : DS1, DS2 (secondaire)
 *     • EN  : FIRST_CA/FCA, SECOND_CA/SCA, EXAM/EXAMINATION (piste EN)
 *   Deux familles différentes peuvent partager un mois (ex : INT1 et DS1
 *   tous deux en octobre).
 *
 * Le MOIS est dérivé de la date EFFECTIVE des évaluations programmées du
 * type (endDate sinon evaluationDate/startDate — mode = mois le plus
 * fréquent, repli : 1re date chronologique).
 *
 * Formats :
 *   FR : « Évaluation mensuelle 1 – mois d'octobre 2026 »
 *        (contraction « mois d' » devant voyelle : avril, août, octobre)
 *   EN : « First CA – October 2026 »
 *
 * Si aucune évaluation programmée n'existe pour le type, on renvoie le nom
 * complet seul (« Évaluation mensuelle 1 ») — jamais le code brut.
 */

// ─── Noms complets standard par code (repli si le nom en base manque) ───────

const EVAL_NAMES: Record<string, { fr: string; en: string }> = {
  // Maternelle / Primaire FR
  EM1: { fr: 'Évaluation mensuelle 1', en: 'Monthly Evaluation 1' },
  EM2: { fr: 'Évaluation mensuelle 2', en: 'Monthly Evaluation 2' },
  EM3: { fr: 'Évaluation mensuelle 3', en: 'Monthly Evaluation 3' },
  EM4: { fr: 'Évaluation mensuelle 4', en: 'Monthly Evaluation 4' },
  EC: { fr: 'Évaluation certificative', en: 'Certifying Assessment' },
  EP: { fr: 'Évaluation de passage', en: 'Promotion Assessment' },
  // Secondaire FR (2 familles de codes : INT1/IE1…)
  INT1: { fr: 'Interrogation écrite 1', en: 'Written Quiz 1' },
  INT2: { fr: 'Interrogation écrite 2', en: 'Written Quiz 2' },
  IE1: { fr: 'Interrogation écrite 1', en: 'Written Quiz 1' },
  IE2: { fr: 'Interrogation écrite 2', en: 'Written Quiz 2' },
  DS1: { fr: 'Devoir surveillé 1', en: 'Supervised Assignment 1' },
  DS2: { fr: 'Devoir surveillé 2', en: 'Supervised Assignment 2' },
  // Piste EN (2 familles de codes)
  FCA: { fr: 'First CA', en: 'First CA' },
  FIRST_CA: { fr: 'First CA', en: 'First CA' },
  SCA: { fr: 'Second CA', en: 'Second CA' },
  SECOND_CA: { fr: 'Second CA', en: 'Second CA' },
  EXAM: { fr: 'Examination', en: 'Examination' },
  EXAMINATION: { fr: 'Examination', en: 'Examination' },
};

/** Nom complet d'un type d'évaluation (jamais le code brut). */
export function evalTypeName(code?: string | null, name?: string | null, lang: 'FR' | 'EN' = 'FR'): string {
  if (name && name.trim()) {
    // Le nom en base est prioritaire (ex: « Évaluation mensuelle 1 »)
    return name.trim();
  }
  if (code) {
    const std = EVAL_NAMES[code.toUpperCase()];
    if (std) return lang === 'EN' ? std.en : std.fr;
  }
  return name || code || 'Évaluation';
}

// ─── Mois ────────────────────────────────────────────────────────────────────

const MONTHS_FR = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin',
  'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
const MONTHS_EN = ['January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December'];

/**
 * ⭐ 2026-12-18 — Date EFFECTIVE d'une évaluation pour l'attribution du mois :
 * la DATE DE FIN d'abord (une évaluation du mois de novembre peut démarrer
 * le 30 octobre — c'est sa fin qui dit pour quel mois elle est faite), sinon
 * evaluationDate (date de démarrage enregistrée par le formulaire), sinon
 * startDate, sinon date.
 */
export function evalEffectiveDate(ev: any): Date | null {
  const raw = ev?.endDate || ev?.evaluationDate || ev?.startDate || ev?.date;
  if (!raw) return null;
  const d = new Date(raw);
  return isNaN(d.getTime()) ? null : d;
}

/**
 * « mois d'octobre 2026 » / « mois de novembre 2026 » (FR — contraction
 * devant voyelle) ou « October 2026 » (EN).
 */
export function monthLabel(date: Date | string, lang: 'FR' | 'EN' = 'FR'): string {
  const d = typeof date === 'string' ? new Date(date) : date;
  if (isNaN(d.getTime())) return '';
  const m = d.getMonth();
  const y = d.getFullYear();
  if (lang === 'EN') return `${MONTHS_EN[m]} ${y}`;
  const mois = MONTHS_FR[m];
  const contraction = 'aàâeéèêëiîïoôuûùyh'.includes(mois[0]);
  return `mois ${contraction ? `d'${mois}` : `de ${mois}`} ${y}`;
}

/**
 * Libellé du mois dérivé d'une liste d'évaluations : le mois le plus
 * fréquent parmi les dates EFFECTIVES (date de fin en priorité — repli :
 * evaluationDate/startDate ; 1re date chronologique en cas d'égalité).
 */
export function monthLabelForEvals(evals: any[], lang: 'FR' | 'EN' = 'FR'): string | null {
  const dates = (evals || [])
    .map((ev) => evalEffectiveDate(ev))
    .filter((d): d is Date => d !== null)
    .sort((a, b) => a.getTime() - b.getTime());
  if (dates.length === 0) return null;
  // Clé année-mois → occurrences
  const counts = new Map<string, number>();
  for (const d of dates) {
    const key = `${d.getFullYear()}-${d.getMonth()}`;
    counts.set(key, (counts.get(key) || 0) + 1);
  }
  let bestKey: string | null = null;
  let bestCount = -1;
  for (const [k, c] of counts) {
    if (c > bestCount || (c === bestCount && !bestKey)) { bestKey = k; bestCount = c; }
  }
  const [y, m] = (bestKey as string).split('-').map(Number);
  const ref = new Date(y, m, 1);
  return monthLabel(ref, lang);
}

// ─── Familles d'évaluations mensuelles (anti-collision de mois) ─────────────

/**
 * ⭐ 2026-12-18 — Familles : au sein d'une famille (et d'un scope
 * classe × période), chaque évaluation occupe SON mois — jamais deux fois le
 * même. EM = séquence mensuelle maternelle/primaire (EM1..EM4, EC, EP) ;
 * INT = interrogations écrites secondaires ; DS = devoirs surveillés ;
 * EN = piste anglophone. Les codes hors famille ne sont pas décalés.
 */
const EVAL_FAMILIES: Array<{ family: string; codes: string[] }> = [
  { family: 'EM', codes: ['EM1', 'EM2', 'EM3', 'EM4', 'EC', 'EP'] },
  { family: 'INT', codes: ['INT1', 'INT2', 'IE1', 'IE2'] },
  { family: 'DS', codes: ['DS1', 'DS2'] },
  { family: 'EN', codes: ['FIRST_CA', 'FCA', 'SECOND_CA', 'SCA', 'EXAM', 'EXAMINATION'] },
];

/** Index code → { family, position dans la famille } */
const FAMILY_INDEX: Record<string, { family: string; order: number }> = (() => {
  const idx: Record<string, { family: string; order: number }> = {};
  for (const { family, codes } of EVAL_FAMILIES) {
    codes.forEach((code, i) => { idx[code] = { family, order: i }; });
  }
  return idx;
})();

/** Mois suivant (gère le passage décembre → janvier de l'année suivante). */
function nextMonth(d: Date): Date {
  return new Date(d.getFullYear(), d.getMonth() + 1, 1);
}

/**
 * ⭐ 2026-12-18 — Résolution des mois PAR CODE pour un scope (classe ×
 * période) avec anti-collision familiale :
 *   1. chaque code reçoit le mois le plus fréquent de ses dates effectives
 *      (date de FIN prioritaire) ;
 *   2. dans chaque famille, les codes triés chronologiquement se voient
 *      attribuer des mois STRICTEMENT croissants — si EM1 est le mois
 *      d'octobre, EM2 (même terminant en octobre) est poussée en novembre,
 *      puis EC en décembre, etc.
 * Retour : Map code (MAJUSCULE) → Date (1er jour du mois attribué).
 */
export function resolveEvalMonthsByCode(evals: any[]): Map<string, Date> {
  const out = new Map<string, Date>();
  // 1. Mois « brut » par code : mois le plus fréquent des dates effectives.
  const rawByCode = new Map<string, { counts: Map<string, number> }>();
  for (const ev of evals || []) {
    const code = ev?.evaluationType?.code;
    if (!code) continue;
    const d = evalEffectiveDate(ev);
    if (!d) continue;
    const key = code.toUpperCase();
    if (!rawByCode.has(key)) rawByCode.set(key, { counts: new Map() });
    const rec = rawByCode.get(key)!;
    const mk = `${d.getFullYear()}-${String(d.getMonth()).padStart(2, '0')}`;
    rec.counts.set(mk, (rec.counts.get(mk) || 0) + 1);
  }
  const monthOf = (code: string): Date | null => {
    const rec = rawByCode.get(code);
    if (!rec) return null;
    let bestKey: string | null = null;
    let bestCount = -1;
    for (const [k, c] of rec.counts) {
      // Égalité → le mois le plus ANCIEN l'emporte (clé 'YYYY-MM' paddée =
      // ordre lexicographique = ordre chronologique).
      if (c > bestCount || (c === bestCount && bestKey !== null && k < bestKey)) {
        bestKey = k; bestCount = c;
      }
    }
    if (!bestKey) return null;
    const [y, m] = bestKey.split('-').map(Number);
    return new Date(y, m, 1);
  };
  // 2. Anti-collision par famille : mois strictement croissants.
  const byFamily = new Map<string, string[]>();
  for (const code of rawByCode.keys()) {
    const fam = FAMILY_INDEX[code]?.family;
    if (!fam) continue;
    if (!byFamily.has(fam)) byFamily.set(fam, []);
    byFamily.get(fam)!.push(code);
  }
  for (const codes of rawByCode.keys()) {
    // Codes hors famille : mois brut tel quel.
    if (!FAMILY_INDEX[codes]) {
      const m = monthOf(codes);
      if (m) out.set(codes, m);
    }
  }
  for (const [family, codes] of byFamily) {
    // Tri : chronologique (mois brut), puis ordre canonique de la famille
    // (EM1 avant EM2 avant EC…) pour départager les ex æquo.
    const withMonth = codes
      .map((code) => ({ code, month: monthOf(code), order: FAMILY_INDEX[code]?.order ?? 99 }))
      .filter((x): x is { code: string; month: Date; order: number } => x.month !== null);
    withMonth.sort((a, b) =>
      a.month.getTime() - b.month.getTime() || a.order - b.order);
    let prev: Date | null = null;
    for (const { code, month } of withMonth) {
      let assigned = month;
      if (prev && assigned.getTime() <= prev.getTime()) {
        // Collision avec le mois (ou un mois antérieur) de la précédente
        // évaluation de la famille → pousse au mois suivant disponible.
        assigned = nextMonth(prev);
      }
      out.set(code, assigned);
      prev = assigned;
    }
  }
  return out;
}

/**
 * Libellé ENRICHI complet : « Évaluation mensuelle 1 – mois d'octobre 2026 ».
 * `evalsOfThisType` = évaluations programmées de CE type (période courante).
 * Sans évaluation programmée : nom complet seul.
 *
 * ⚠️ Contexte mono-type : le mois est dérivé des dates effectives SANS
 * anti-collision familiale. Pour un libellé tenant compte des autres types
 * du scope (EM1 déjà en octobre → EM2 en novembre), utiliser buildEvalLabels
 * qui résout TOUS les codes du scope ensemble.
 */
export function enrichedEvalLabel(
  code?: string | null,
  name?: string | null,
  evalsOfThisType: any[] = [],
  lang: 'FR' | 'EN' = 'FR',
): string {
  const fullName = evalTypeName(code, name, lang);
  const mois = monthLabelForEvals(evalsOfThisType, lang);
  return mois ? `${fullName} – ${mois}` : fullName;
}

/**
 * Map code → libellé enrichi, construite depuis une liste d'évaluations
 * (chacune avec evaluationType.code + dates) D'UN MÊME SCOPE
 * (classe × période) : les mois sont résolus ENSEMBLE avec la règle
 * anti-collision familiale — la 2e évaluation d'un trimestre ne peut pas
 * porter le mois de la 1re.
 *
 * Ex : buildEvalLabels(evals, 'FR') →
 *   { EM1: 'Évaluation mensuelle 1 – mois d'octobre 2026',
 *     EM2: 'Évaluation mensuelle 2 – mois de novembre 2026',
 *     EC:  'Évaluation certificative – mois de décembre 2026' }
 */
export function buildEvalLabels(evals: any[], lang: 'FR' | 'EN' = 'FR'): Record<string, string> {
  const byCode = new Map<string, { name?: string | null; evals: any[] }>();
  for (const ev of evals || []) {
    const code = ev?.evaluationType?.code;
    if (!code) continue;
    if (!byCode.has(code)) byCode.set(code, { name: ev.evaluationType?.name, evals: [] });
    byCode.get(code)!.evals.push(ev);
  }
  const months = resolveEvalMonthsByCode(evals);
  const labels: Record<string, string> = {};
  for (const [code, { name }] of byCode) {
    const fullName = evalTypeName(code, name, lang);
    const month = months.get(code.toUpperCase());
    labels[code] = month ? `${fullName} – ${monthLabel(month, lang)}` : fullName;
  }
  return labels;
}

/**
 * Map periodId → Map code → libellé enrichi (pour les vues multi-périodes :
 * tableau annuel, moyennes trimestrielles).
 */
export function buildEvalLabelsByPeriod(evals: any[], lang: 'FR' | 'EN' = 'FR'): Record<string, Record<string, string>> {
  const byPeriod = new Map<string, any[]>();
  for (const ev of evals || []) {
    const pid = ev?.period?.id || ev?.periodId;
    if (!pid) continue;
    if (!byPeriod.has(pid)) byPeriod.set(pid, []);
    byPeriod.get(pid)!.push(ev);
  }
  const out: Record<string, Record<string, string>> = {};
  for (const [pid, list] of byPeriod) out[pid] = buildEvalLabels(list, lang);
  return out;
}

/**
 * Deux lignes d'un en-tête de colonne : nom complet (ligne 1) + mois
 * (ligne 2, plus petit). Retourne { name, month } ou null si pas de mois.
 */
export function splitEnrichedLabel(label?: string): { name: string; month: string | null } | null {
  if (!label) return null;
  const idx = label.lastIndexOf(' – mois ');
  if (idx === -1) {
    // piste EN : « First CA – October 2026 »
    const m = label.match(/^(.*) – ([A-Z][a-z]+ \d{4})$/);
    if (m) return { name: m[1], month: m[2] };
    return { name: label, month: null };
  }
  return { name: label.slice(0, idx), month: label.slice(idx + 3) }; // +3 = ' – '
}
