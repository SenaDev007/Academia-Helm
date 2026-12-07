/**
 * ============================================================================
 * DeferredRoutePrefetch — préchargement différé des modules du rôle
 * ============================================================================
 *
 * ⭐ PERFORMANCE (chantier GTMetrix — spéc. §3 « Découpage du code par rôle »)
 *
 * Constat : les sidebars utilisent des <Link> Next.js. En production, App
 * Router précharge par défaut les segments de route de TOUS les liens visibles
 * → au premier rendu d'un dashboard, le navigateur télécharge les chunks JS
 * de TOUS les modules de la sidebar (finance, RH, pédagogie, cantine…),
 * même ceux que le rôle n'utilisera jamais. Budget GTMetrix explosé
 * (< 2 Mo / < 50 requêtes par vue).
 *
 * Correctif en deux volets :
 *   1. `prefetch={false}` sur les <Link> des 4 shells (AdminPortalShell,
 *      PilotageSidebar, teacher/layout, parent/layout) → 0 chunk module
 *      au premier écran.
 *   2. CE COMPOSANT : une fois le premier écran rendu et le thread principal
 *      au repos (requestIdleCallback), on précharge en arrière-plan les
 *      routes du rôle connecté — conformément à la spec : « charger le reste
 *      en arrière-plan une fois l'écran initial rendu (préchargement différé),
 *      pas au chargement initial ».
 *
 * ⭐ DEUX POLITIQUES (déc. 2026 — retour promoteur « sur mobile, quand on
 *    bascule d'un module à un autre, la page loading apparaît et ne fait que
 *    charger ») :
 *
 *    - DESKTOP : top-3 routes du rôle (historique, budget bande passante).
 *      Les autres modules se chargent au clic (~300-600 ms en broadband).
 *
 *    - MOBILE (app Android Capacitor + navigateurs téléphone) : le CLIC
 *      déclenche le téléchargement RSC + chunks SUR LE RÉSEAU MOBILE, où
 *      chaque transition prend plusieurs secondes → l'utilisateur ne voit
 *      que des skeletons. Sur téléphone on précharge donc en arrière-plan
 *      TOUS les modules visibles du rôle (catalogue par portail, filtré par
 *      getVisibleModulesForRole), séquencés 400 ms par 400 ms pour ne jamais
 *      saturer la bande passante : la navigation entre modules devient
 *      INSTANTANÉE — identique à la version web de bureau. Le premier écran
 *      n'est PAS impacté (préchargement démarré en idle, après le rendu).
 *
 * Notes :
 * - router.prefetch() est un no-op si la route est déjà en cache client.
 * - Le préchargement n'attend AUCUNE donnée réseau : seuls les segments
 *   statiques (chunks + RSC shell) sont récupérés, jamais les réponses API.
 * - Idempotent et silencieux : aucune erreur remontée si une route n'existe
 *   pas pour le rôle (le prefetch d'une route non autorisée ne télécharge
 *   que son shell de redirection).
 * ============================================================================
 */

'use client';

import { useEffect } from 'react';
import { useRouter } from 'next/navigation';
import { isMobileDevice } from '@/lib/pwa/mobile-experience';
import { getPortalForRole, getVisibleModulesForRole } from '@/lib/auth/role-portal-map';

/** Filet de secours si requestIdleCallback n'est pas disponible (ms). */
const FALLBACK_DELAY_MS = 5000;

/**
 * Top-modules par rôle (max 3 — le reste se charge au clic, ~300-600 ms).
 * Les rôles non listés n'ont pas de prefetch différé (comportement neutre).
 * ⭐ Desktop uniquement — sur téléphone, cf. MOBILE_*_CATALOG ci-dessous.
 */
const ROLE_TOP_ROUTES: Record<string, string[]> = {
  // Direction
  DIRECTOR: ['/app/students', '/app/finance', '/app/pedagogy'],
  DIRECTEUR: ['/app/students', '/app/finance', '/app/pedagogy'],
  SUPER_DIRECTOR: ['/app/students', '/app/finance', '/app/pedagogy'],
  // Secrétariat
  SECRETAIRE: ['/app/students', '/app/communication', '/app/finance'],
  // Comptabilité
  COMPTABLE: ['/app/finance', '/app/students'],
  ACCOUNTANT: ['/app/finance', '/app/students'],
  SECRETAIRE_COMPTABLE: ['/app/finance', '/app/students'],
  // Vie scolaire
  SURVEILLANT: ['/app/pedagogy', '/app/students'],
  CENSEUR: ['/app/pedagogy', '/app/exams'],
  // Promoteur & administration
  PROMOTER: ['/app/finance', '/app/students', '/app/hr'],
  PROMOTEUR: ['/app/finance', '/app/students', '/app/hr'],
  ADMIN: ['/app/students', '/app/finance', '/app/pedagogy'],
  // Portails dédiés
  TEACHER: ['/app/teacher/pedagogy', '/app/teacher/exam-preparation', '/app/teacher/timetable'],
  ENSEIGNANT: ['/app/teacher/pedagogy', '/app/teacher/exam-preparation', '/app/teacher/timetable'],
  // ⭐ 2026-12-08 — routes réelles (les anciennes /notes et /finance
  //    n'existent plus sous /app/parent → prefetch 404 inutile)
  PARENT: ['/app/parent/children', '/app/parent/results', '/app/parent/payments'],
};

/**
 * ⭐ MOBILE — catalogue complet des routes modules du portail ÉCOLE.
 * Chaque entrée peut être filtrée par une visibilité getVisibleModulesForRole ;
 * une route non autorisée pour le rôle ne précharge que son shell de
 * redirection (coût négligeable, cf. Notes ci-dessus).
 */
const MOBILE_SCHOOL_CATALOG: Array<{ route: string; gate?: keyof ReturnType<typeof getVisibleModulesForRole> }> = [
  { route: '/app' },
  { route: '/app/students', gate: 'showStudentModules' },
  { route: '/app/pedagogy', gate: 'showPedagogyModules' },
  { route: '/app/finance', gate: 'showFinanceModules' },
  { route: '/app/exams', gate: 'showExamModules' },
  { route: '/app/hr', gate: 'showHrModules' },
  { route: '/app/communication', gate: 'showCommunicationModules' },
  { route: '/app/discipline', gate: 'showDirectionModules' },
  { route: '/app/federis', gate: 'showDirectionModules' },
  { route: '/app/cms', gate: 'showDirectionModules' },
  { route: '/app/canteen', gate: 'showSupplementaryModules' },
  { route: '/app/shop', gate: 'showSupplementaryModules' },
  { route: '/app/settings', gate: 'showSettingsModules' },
];

/** ⭐ MOBILE — catalogue complet du portail ENSEIGNANT (routes /app/teacher). */
const MOBILE_TEACHER_CATALOG: string[] = [
  '/app/teacher',
  '/app/teacher/pedagogy',
  '/app/teacher/classes',
  '/app/teacher/exams',
  '/app/teacher/exam-preparation',
  '/app/teacher/timetable',
  '/app/teacher/communication',
  '/app/teacher/presence',
  '/app/teacher/tasks',
  '/app/teacher/annual-planning',
  '/app/teacher/paie',
  '/app/teacher/parametres',
];

/** ⭐ MOBILE — catalogue complet du portail PARENT/ÉLÈVE (routes /app/parent). */
const MOBILE_PARENT_CATALOG: string[] = [
  '/app/parent',
  '/app/parent/children',
  '/app/parent/results',
  '/app/parent/payments',
  '/app/parent/messages',
  '/app/parent/attendance',
  '/app/parent/timetable',
  '/app/parent/cahier-journal',
  '/app/parent/documents',
  '/app/parent/tasks',
];

/** ⭐ MOBILE — catalogue du back-office PLATEFORME (routes /platform). */
const MOBILE_PLATFORM_CATALOG: string[] = [
  '/platform',
  '/platform/tenants',
  '/platform/subscriptions',
  '/platform/billing',
  '/platform/payments',
  '/platform/users',
  '/platform/modules',
  '/platform/rbac',
  '/platform/monitoring',
  '/platform/audit',
  '/platform/settings',
];

/**
 * Suffixes de niveau pouvant être collés au rôle de base par l'agrégation
 * backend (ex: 'PROMOTEUR_MAT_PRI', 'SECRETAIRE_PRIMAIRE') — même logique que
 * role-portal-map.ts : on dérive le rôle de BASE avant de résoudre le portail.
 */
const LEVEL_SUFFIX_RE = /_(MAT_PRI|MATERNELLE|PRIMAIRE|SECONDAIRE|MAT|PRI|SEC|GEN|EN)$/;

/** Détection enseignant / parent pour les rôles absents du mapping canonique
 *  (ex: 'ENSEIGNANT' stocké en DB, absent de ROLE_TO_PORTAL). */
const TEACHER_ROLE_RE = /(TEACHER|ENSEIGNANT|PROFESSEUR|EXAMINER|TUTOR|MENTOR)/i;
const PARENT_ROLE_RE = /(PARENT|GUARDIAN|STUDENT|ALUMNI)/i;

/** Portail effectif pour le prefetch (tolérant aux rôles niveau-spécifiés). */
function resolvePrefetchPortal(role: string): 'PLATFORM' | 'SCHOOL' | 'TEACHER' | 'PARENT' {
  if (!role) return 'SCHOOL';
  const base = role.replace(LEVEL_SUFFIX_RE, '');
  const upper = (base || role).toUpperCase();
  if (upper.startsWith('PLATFORM') || upper === 'SUPER_ADMIN') return 'PLATFORM';
  if (TEACHER_ROLE_RE.test(upper)) return 'TEACHER';
  if (PARENT_ROLE_RE.test(upper)) return 'PARENT';
  const portal = getPortalForRole(base || role);
  return portal === 'PUBLIC' ? 'SCHOOL' : portal;
}

export function DeferredRoutePrefetch({ role }: { role?: string }) {
  const router = useRouter();

  useEffect(() => {
    if (!role) return;

    // ── Détermination de la liste à précharger ──────────────────────────
    let routes: string[] = [];
    const portal = resolvePrefetchPortal(role);

    if (isMobileDevice()) {
      // ⭐ MOBILE — TOUS les modules visibles du portail : navigation entre
      //    modules instantanée (les chunks + shells RSC sont en cache avant
      //    le premier clic). L'ordre du catalogue place les modules les plus
      //    utilisés en tête (préchargés en premier).
      if (portal === 'TEACHER') {
        routes = MOBILE_TEACHER_CATALOG;
      } else if (portal === 'PARENT') {
        routes = MOBILE_PARENT_CATALOG;
      } else if (portal === 'PLATFORM') {
        routes = MOBILE_PLATFORM_CATALOG;
      } else {
        const visibility = getVisibleModulesForRole(role);
        routes = MOBILE_SCHOOL_CATALOG.filter(
          ({ gate }) => !gate || visibility[gate],
        ).map(({ route }) => route);
      }
    } else {
      // DESKTOP — top-3 historique (budget bande passante inchangé).
      routes = ROLE_TOP_ROUTES[role] || ROLE_TOP_ROUTES[role.replace(LEVEL_SUFFIX_RE, '')] || [];
    }

    if (routes.length === 0) return;

    let cancelled = false;
    const prefetchRoutes = () => {
      if (cancelled) return;
      // Séquencé (et non boucle for-await) : chaque prefetch reste léger,
      // le thread principal n'est jamais bloqué plus de quelques ms.
      routes.forEach((route, i) => {
        setTimeout(() => {
          if (!cancelled) {
            try {
              router.prefetch(route);
            } catch {
              /* silencieux — route inconnue du rôle : no-op */
            }
          }
        }, i * 400);
      });
    };

    const ric = typeof window !== 'undefined'
      ? (window as Window & typeof globalThis).requestIdleCallback
      : undefined;

    let handle: number | ReturnType<typeof setTimeout> | undefined;
    if (typeof ric === 'function') {
      handle = ric(prefetchRoutes, { timeout: FALLBACK_DELAY_MS });
    } else {
      handle = setTimeout(prefetchRoutes, FALLBACK_DELAY_MS);
    }

    return () => {
      cancelled = true;
      if (typeof handle === 'number' && typeof window !== 'undefined') {
        const cic = (window as Window & typeof globalThis).cancelIdleCallback;
        if (typeof cic === 'function') cic(handle);
      } else if (handle !== undefined) {
        clearTimeout(handle as ReturnType<typeof setTimeout>);
      }
    };
  }, [role, router]);

  return null;
}

export default DeferredRoutePrefetch;
