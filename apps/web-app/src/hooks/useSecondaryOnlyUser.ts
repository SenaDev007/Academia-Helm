'use client';

/**
 * ============================================================================
 * USE SECONDARY ONLY USER — l'utilisateur est-il restreint au SEUL secondaire ?
 * ============================================================================
 *
 * ⭐ 2026-09-15 — Filtrage par niveau scolaire (retour utilisateur) :
 * certaines fonctionnalités sont réservées aux niveaux MATERNELLE + PRIMAIRE
 * (Planification annuelle CI-CM2 + Maternelle, cahier journal, fiches
 * pédagogiques, cahier du semainier…). Un utilisateur dont TOUT le périmètre
 * est secondaire (directeur du secondaire, enseignant affecté au secondaire)
 * ne doit PAS les voir. Seul le promoteur (et les rôles plateforme) garde
 * accès à tout.
 *
 * ⭐ lot 221 (2026-12) — Source ENSEIGNANT ajoutée :
 * le scope serveur ne restreint PAS les enseignants (allLevels = true) :
 * /api/school-levels renvoie donc pour un enseignant tous les niveaux ACTIVÉS
 * de l'école ([Maternelle, Primaire, Secondaire]) — la détection par niveaux
 * ne conclut JAMAIS pour lui, et la Planification annuelle restait visible
 * pour un prof du secondaire. On déduit alors son périmètre de SES CLASSES
 * ASSIGNÉES (GET /api/pedagogy-space/my-classes, champ schoolLevelName) :
 * toutes secondaires ⇒ secondaire uniquement. Cache module-level + promesse
 * partagée pour éviter les appels en double (layout + dashboard + onglets).
 *
 * Sources (dans l'ordre) :
 *   1. Rôles transverses (promoteur…) ⇒ false immédiat.
 *   2. availableLevels du SchoolLevelContext — déjà pré-filtrées par le scope
 *      serveur (/api/school-levels fusionne settings + bootstrap) : un
 *      directeur MAT_PRI a [Maternelle, Primaire]. ⚠️ Non fiable pour un
 *      ENSEIGNANT (allLevels = true ⇒ tous les niveaux de l'école) ⇒ si un
 *      profil Teacher est détectable, on saute cette source.
 *   3. Fallback synchrone : accréditations du user, puis scope localStorage
 *      (user_scope de /context/bootstrap).
 *   4. Fallback ASYNC enseignant : classes assignées du profil Teacher
 *      (my-classes) — toutes SECONDARY ⇒ true.
 *
 * ⚠️ L'ENFORCEMENT réel reste serveur (applyLevelScope / AccessScopeGuard) ;
 *    ce hook ne pilote que la VISIBILITÉ UI (onglets, raccourcis, sidebar).
 */

import { useEffect, useState } from 'react';
import { useAppSession } from '@/contexts/AppSessionContext';
import { useModuleContext } from '@/hooks/useModuleContext';
import { useSchoolLevel } from '@/hooks/useSchoolLevel';
import { getUserScope } from '@/lib/auth/user-scope';

/** Rôles transverses : voient tout quel que soit le niveau (promoteur…). */
const GLOBAL_ACCESS_ROLES = new Set([
  'PROMOTER',
  'PROMOTEUR',
  'PLATFORM_OWNER',
  'PLATFORM_SUPER_ADMIN',
  'PLATFORM_ADMIN',
  'SUPER_ADMIN',
  'SCHOOL_OWNER',
  'SCHOOL_ADMIN',
  'SUPER_DIRECTOR',
  'DIRECTOR_GENERAL',
  'DIRECTEUR_GENERAL',
]);

const SECONDARY_PATTERN = /SECOND|COLLEGE|LYCEE/i;
const TEACHER_ROLE_PATTERN = /TEACHER|ENSEIGNANT/i;

function codesAreAllSecondary(codes: string[]): boolean {
  return codes.length > 0 && codes.every((c) => SECONDARY_PATTERN.test(String(c)));
}

// ─── Cache module-level (partagé entre toutes les instances du hook) ────────
const teacherClassesCache = new Map<string, boolean>();
const teacherClassesInflight = new Map<string, Promise<boolean | null>>();

async function fetchTeacherClassesAllSecondary(
  teacherId: string,
  academicYearId: string,
): Promise<boolean | null> {
  const key = `${teacherId}|${academicYearId}`;
  if (teacherClassesCache.has(key)) return teacherClassesCache.get(key)!;
  if (!teacherClassesInflight.has(key)) {
    const p = (async () => {
      try {
        const res = await fetch(
          `/api/pedagogy-space/my-classes?teacherId=${encodeURIComponent(teacherId)}&academicYearId=${encodeURIComponent(academicYearId)}`,
          { credentials: 'include' },
        );
        if (!res.ok) return null;
        const data = await res.json();
        const classes = Array.isArray(data) ? data : [];
        if (classes.length === 0) return null;
        const allSecondary = classes.every((c: any) =>
          SECONDARY_PATTERN.test(
            String(c?.schoolLevelName || c?.levelCode || c?.levelName || ''),
          ),
        );
        teacherClassesCache.set(key, allSecondary);
        return allSecondary;
      } catch {
        return null;
      } finally {
        teacherClassesInflight.delete(key);
      }
    })();
    teacherClassesInflight.set(key, p);
  }
  return teacherClassesInflight.get(key)!;
}

export function useSecondaryOnlyUser(): boolean {
  const { user } = useAppSession();
  const { academicYear } = useModuleContext();
  const { availableLevels, isLoading } = useSchoolLevel();
  // ⭐ Résultat du fallback enseignant (classes assignées) — null tant que
  //    non résolu : le hook reste synchrone sur ses sources 1-3.
  const [classesAllSecondary, setClassesAllSecondary] = useState<boolean | null>(null);

  const teacherId = (user as any)?.teacherId || user?.id || '';
  const role = (user?.role || '').toUpperCase();
  const hasTeacherProfile = !!teacherId && (
    TEACHER_ROLE_PATTERN.test(role) || !!(user as any)?.teacherId
  );

  // ⭐ lot 221 : périmètre dérivé des CLASSES du profil Teacher (async, caché)
  useEffect(() => {
    if (!teacherId || !academicYear?.id) return;
    if (GLOBAL_ACCESS_ROLES.has(role)) return;
    let cancelled = false;
    fetchTeacherClassesAllSecondary(teacherId, academicYear.id).then((v) => {
      if (!cancelled && v !== null) setClassesAllSecondary(v);
    });
    return () => {
      cancelled = true;
    };
  }, [teacherId, academicYear?.id, role]);

  // 1. Rôles transverses : voient tout.
  if (GLOBAL_ACCESS_ROLES.has(role)) return false;

  // 2. Niveaux scopés serveur (directeurs, comptables à périmètre restreint).
  //    ⚠️ INAPPLICABLE à un enseignant : son scope est allLevels=true et
  //    /api/school-levels reflète les niveaux ACTIVÉS de l'école, pas les siens.
  if (!hasTeacherProfile && !isLoading && Array.isArray(availableLevels)) {
    const realLevels = availableLevels.filter((l) => l && l.id !== 'ALL');
    if (realLevels.length > 0) {
      return realLevels.every((l) => SECONDARY_PATTERN.test(l.code || ''));
    }
  }

  // 3. Fallbacks synchrones (premiers rendus / contexte en cours de chargement)
  const accreditations = (user as any)?.accreditations as string[] | undefined;
  if (Array.isArray(accreditations) && accreditations.length > 0) {
    return codesAreAllSecondary(accreditations.map(String));
  }
  const scope = getUserScope();
  if (scope && scope.allLevels === false && Array.isArray(scope.levelCodes)) {
    return codesAreAllSecondary(scope.levelCodes);
  }

  // 4. Enseignant : périmètre = SES classes assignées (résolu async + cache).
  return classesAllSecondary === true;
}
