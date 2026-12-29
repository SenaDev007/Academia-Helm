/**
 * ⭐ 2026-12-29 — Matière EPS + aptitude sportive (étape « Santé & Sport »).
 *
 * À l'inscription et à l'admission, l'élève est déclaré APTE ou INAPTE aux
 * activités sportives. Un élève INAPTE ne peut pas être noté en EPS : sa
 * cellule EPS affiche « INAPTE » en rouge (saisie, validation, registre,
 * rattrapage, bulletin) et son EPS est exclue de ses moyennes générales.
 *
 * ⚠️ Ne matche JAMAIS « Physique » seul : « Physique Chimie et Technologie »
 * (code PCT) est une matière SCIENTIFIQUE, jamais l'EPS.
 */

/** Normalise : majuscules + suppression des accents + espaces compactés. */
export function normalizeUpper(v?: string | null): string {
  return String(v || '')
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/\s+/g, ' ')
    .trim()
    .toUpperCase();
}

/**
 * Détermine si une matière est l'Éducation Physique et Sportive (EPS).
 * Matche : code commençant par « EPS » (EPS-09/EPS-10/EPS-13…), abbreviation
 * « EPS », sigle « E.P.S. », nom contenant « EDUCATION PHYSIQUE », ou nom égal
 * à EPS / SPORT / EDUCATION SPORTIVE (accents ignorés).
 */
export function isEpsSubject(
  s?: { code?: string | null; name?: string | null; abbreviation?: string | null } | null,
): boolean {
  if (!s) return false;
  const code = normalizeUpper(s.code);
  const abbr = normalizeUpper(s.abbreviation);
  const name = normalizeUpper(s.name);
  if (code.startsWith('EPS')) return true;
  if (abbr === 'EPS') return true;
  if (/\bE\.?\s?P\.?\s?S\.?\b/.test(name)) return true;
  if (name.includes('EDUCATION PHYSIQUE')) return true;
  return /^(SPORT|EDUCATION SPORTIVE|EDUCATION PHYSIQUE ET SPORTIVE)$/.test(name);
}

/** true si l'aptitude sportive vaut exactement « INAPTE » (null/autre = apte). */
export const isSportInapte = (a?: string | null): boolean =>
  normalizeUpper(a) === 'INAPTE';
