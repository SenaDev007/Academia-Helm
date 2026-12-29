/**
 * ============================================================================
 * ⭐ 2026-12-29 — APTITUDE SPORTIVE / MATIÈRE EPS (demande promoteur)
 * ============================================================================
 * Étape « Santé & Sport » (inscription + admission) : l'élève est déclaré
 * APTE ou INAPTE aux activités sportives. Un élève INAPTE :
 *   - ne peut pas recevoir de note en EPS (cellule « INAPTE » rouge partout :
 *     saisie, validation, déverrouillage, rattrapage, registre, bulletin) ;
 *   - a son EPS EXCLUE de ses moyennes (générale, totaux, rang, mentions).
 *
 * IDENTIFICATION DE LA MATIÈRE EPS — le code est seedé côté backend
 * (EPS-09 primaire / EPS-10 secondaire, cf. subjects-prisma.service.ts
 * seedDefaultSubjects) mais le nom/code restent ÉDITABLES par l'école →
 * matcher tolérant code / abbreviation / nom normalisé.
 *
 * ⚠️ NE JAMAIS matcher « Physique » seul : « Physique Chimie et Technologie »
 * (PCT-08) est une matière SCIENTIFIQUE, jamais l'EPS.
 * ============================================================================
 */

/** Valeurs canoniques de l'aptitude sportive (champ Student.sportAptitude). */
export const SPORT_APTITUDE_APTE = 'APTE';
export const SPORT_APTITUDE_INAPTE = 'INAPTE';

/** Normalise une chaîne : majuscules + suppression des accents. */
function normalizeName(value: string | null | undefined): string {
  return String(value || '')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/\s+/g, ' ')
    .trim()
    .toUpperCase();
}

/**
 * Détermine si une matière est l'Éducation Physique et Sportive (EPS).
 * Matche par : code commençant par « EPS » (EPS-09, EPS-10, EPS-13…),
 * abbreviation « EPS », sigle « E.P.S. », nom contenant « EDUCATION PHYSIQUE »
 * ou égal à EPS/SPORT/EDUCATION SPORTIVE (accents ignorés).
 */
export function isEpsSubject(
  subject?: { code?: string | null; name?: string | null; abbreviation?: string | null } | null,
): boolean {
  if (!subject) return false;
  const code = normalizeName(subject.code);
  const abbreviation = normalizeName(subject.abbreviation);
  const name = normalizeName(subject.name);

  if (code.startsWith('EPS')) return true;
  if (abbreviation === 'EPS') return true;
  // Sigle « E.P.S. » / « EPS » dans le nom (bords de mot)
  if (/\bE\.?\s?P\.?\s?S\.?\b/.test(name)) return true;
  if (name.includes('EDUCATION PHYSIQUE')) return true;
  if (/^(SPORT|EDUCATION SPORTIVE|EDUCATION PHYSIQUE ET SPORTIVE)$/.test(name)) return true;
  return false;
}

/** true si l'aptitude vaut exactement 'INAPTE' (null/autre = apte). */
export function isSportInapte(aptitude?: string | null): boolean {
  return normalizeName(aptitude) === SPORT_APTITUDE_INAPTE;
}

/** Normalise une valeur d'aptitude entrante : 'APTE' | 'INAPTE' | null. */
export function normalizeSportAptitude(value?: string | null): string | null {
  const v = normalizeName(value);
  if (v === SPORT_APTITUDE_INAPTE) return SPORT_APTITUDE_INAPTE;
  if (v === SPORT_APTITUDE_APTE || v === '') return value == null ? null : SPORT_APTITUDE_APTE;
  return null;
}
