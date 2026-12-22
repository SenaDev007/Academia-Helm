/**
 * Test du resolver de contact WhatsApp avec les DONNÉES RÉELLES du tenant
 * CSP Mon Avenir Plus N'Dali (diagnostic prod du 23/12/2026).
 *
 * Attendu :
 *   élève MATERNELLE/PRIMAIRE (students) → Sanni TABE (+2290197593162,
 *     COMPTABLE MAT_PRI) — PLUS JAMAIS Narcisse (secrétariat secondaire) ;
 *   élève SECONDAIRE (students) → Narcisse (+2290194172725, SECRETAIRE_COMPTABLE SEC) ;
 *   finance MAT → Sanni TABE ; finance SEC → Narcisse ;
 *   exams MAT → Mathieu AGANI (DIRECTEUR MAT_PRI) ; exams SEC → null
 *     (DIRECTEUR SEC sans téléphone — pas de repli hors niveau) ;
 *   studentId → niveau résolu depuis l'élève ;
 *   niveau inconnu → générique NON contradict (Narcisse).
 */
const { WhatsAppContactResolverService } =
  require('./build/dist/communication/services/resolver.js');

/* ── Données réelles du tenant (diag prod 23/12) ── */
const TENANT = 'e0aaa032-bf95-494a-8dfb-7ea62d9fcdeb';
const LEVELS = {
  MAT: { id: 'lvl-mat', code: 'MATERNELLE', name: 'Maternelle' },
  PRI: { id: 'lvl-pri', code: 'PRIMAIRE', name: 'Primaire' },
  SEC: { id: 'lvl-sec', code: 'SECONDAIRE', name: 'Secondaire' },
};
const ASSIGNMENTS = [
  { adminRole: 'DIRECTEUR', schoolLevelCode: 'SEC', isActive: true, staff: { firstName: 'Julien', lastName: 'OGBON', phone: null } },
  { adminRole: 'DIRECTEUR', schoolLevelCode: 'MAT_PRI', isActive: true, staff: { firstName: 'Mathieu', lastName: 'AGANI', phone: '0197111605' } },
  { adminRole: 'SECRETAIRE_COMPTABLE', schoolLevelCode: 'SEC', isActive: true, staff: { firstName: 'Narcisse Boris', lastName: 'DOUGLA KOSSI', phone: '+2290194172725' } },
  { adminRole: 'ECONOME', schoolLevelCode: 'SEC', isActive: true, staff: { firstName: 'M. Promesse Kévine', lastName: 'OGBON', phone: '+2290157842225' } },
  { adminRole: 'ECONOME', schoolLevelCode: 'MAT_PRI', isActive: true, staff: { firstName: 'M. Promesse Kévine', lastName: 'OGBON', phone: '+2290157842225' } },
  { adminRole: 'COMPTABLE', schoolLevelCode: 'MAT_PRI', isActive: true, staff: { firstName: 'Sanni', lastName: 'TABE', phone: '+2290197593162' } },
];
const STAFF = [
  { id: 'st-julien', firstName: 'Julien', lastName: 'OGBON', phone: null },
  { id: 'st-mathieu', firstName: 'Mathieu', lastName: 'AGANI', phone: '0197111605' },
  { id: 'st-narcisse', firstName: 'Narcisse Boris', lastName: 'DOUGLA KOSSI', phone: '+2290194172725' },
  { id: 'st-promesse', firstName: 'M. Promesse Kévine', lastName: 'OGBON', phone: '+2290157842225' },
  { id: 'st-sanni', firstName: 'Sanni', lastName: 'TABE', phone: '+2290197593162' },
];
const USERS = [
  { firstName: 'Narcisse Boris', lastName: 'DOUGLA KOSSI', role: 'SECRETAIRE_COMPTABLE', status: 'active' },
  { firstName: 'Narcisse Boris', lastName: 'DOUGLA KOSSI', role: 'SECRETAIRE_COMPTABLE_SEC', status: 'active' },
];

/* ── Prisma mock (mêmes formes de requête que le resolver) ── */
const prisma = {
  student: { findUnique: async () => null },
  studentEnrollment: { findFirst: async () => null },
  schoolLevel: {
    findUnique: async ({ where }) =>
      Object.values(LEVELS).find((l) => l.id === where.id) || null,
  },
  staffAdminAssignment: { findMany: async () => ASSIGNMENTS },
  staff: {
    findMany: async ({ where }) => {
      let rows = STAFF;
      if (where && where.phone && where.phone.not === null) rows = rows.filter((s) => s.phone);
      if (where && where.schoolLevelId) rows = []; // aucun staff scopé niveau dans ce tenant
      return rows;
    },
  },
  user: { findMany: async () => USERS },
  recruiterProfile: { findFirst: async () => null },
};
const phoneSvc = {
  resolveTenantCountryIso: async () => 'BJ',
  normalize: (raw) => {
    const digits = String(raw).replace(/\D/g, '');
    return { ok: true, e164: `+229${digits}` };
  },
};

const resolver = new WhatsAppContactResolverService(prisma, phoneSvc);

let ok = true;
function expect(name, got, wanted) {
  const pass = String(got) === String(wanted);
  console.log(`${pass ? 'PASS' : 'FAIL'} — ${name}  [${got}]`);
  if (!pass) ok = false;
}
const name = (r) => (r ? r.contactName : 'null');
const src = (r) => (r ? r.source : 'null');

(async () => {
  const mat = await resolver.resolve({ tenantId: TENANT, module: 'students', schoolLevelId: LEVELS.MAT.id });
  expect('élève MATERNELLE students → Sanni TABE (fin du numéro figé secondaire)', name(mat), 'Sanni TABE');
  expect('  source = affectation RH COMPTABLE@MAT_PRI', src(mat), 'admin_assignment:COMPTABLE@MAT_PRI');

  const pri = await resolver.resolve({ tenantId: TENANT, module: 'students', schoolLevelId: LEVELS.PRI.id });
  expect('élève PRIMAIRE students → Sanni TABE', name(pri), 'Sanni TABE');

  const sec = await resolver.resolve({ tenantId: TENANT, module: 'students', schoolLevelId: LEVELS.SEC.id });
  expect('élève SECONDAIRE students → Narcisse', name(sec), 'Narcisse Boris DOUGLA KOSSI');
  expect('  source = affectation RH SECRETAIRE_COMPTABLE@SEC', src(sec), 'admin_assignment:SECRETAIRE_COMPTABLE@SEC');

  const finMat = await resolver.resolve({ tenantId: TENANT, module: 'finance', schoolLevelId: LEVELS.MAT.id });
  expect('élève MATERNELLE finance → Sanni TABE', name(finMat), 'Sanni TABE');
  const finSec = await resolver.resolve({ tenantId: TENANT, module: 'finance', schoolLevelId: LEVELS.SEC.id });
  expect('élève SECONDAIRE finance → Narcisse', name(finSec), 'Narcisse Boris DOUGLA KOSSI');

  const exMat = await resolver.resolve({ tenantId: TENANT, module: 'exams', schoolLevelId: LEVELS.MAT.id });
  expect('élève MATERNELLE exams → Mathieu AGANI (directeur MAT_PRI)', name(exMat), 'Mathieu AGANI');
  const exSec = await resolver.resolve({ tenantId: TENANT, module: 'exams', schoolLevelId: LEVELS.SEC.id });
  expect('élève SECONDAIRE exams → Narcisse (directeur SEC sans téléphone → 1er administratif DU MÊME niveau)',
    name(exSec), 'Narcisse Boris DOUGLA KOSSI');

  prisma.student.findUnique = async () => ({
    schoolLevelId: LEVELS.MAT.id,
    schoolLevel: { code: 'MATERNELLE', name: 'Maternelle' },
  });
  const viaStudent = await resolver.resolve({ tenantId: TENANT, module: 'students', studentId: 'eleve-mat' });
  expect('studentId maternel → niveau résolu depuis l\'élève → Sanni TABE', name(viaStudent), 'Sanni TABE');

  prisma.student.findUnique = async () => null;
  const noLevel = await resolver.resolve({ tenantId: TENANT, module: 'students' });
  expect('niveau inconnu → générique non contradict (Narcisse)', name(noLevel), 'Narcisse Boris DOUGLA KOSSI');

  // Scénario alternatif : école AVEC user générique SANS affectation RH
  prisma.staffAdminAssignment.findMany = async () => [];
  prisma.staff.findMany = async () => STAFF.filter((s) => s.phone);
  const genericNoAssign = await resolver.resolve({ tenantId: TENANT, module: 'students', schoolLevelId: LEVELS.MAT.id });
  expect('école sans affectations RH : générique non contradict accepté (Narcisse)', name(genericNoAssign), 'Narcisse Boris DOUGLA KOSSI');

  // Contre-test : user générique affecté ALL → acceptable partout
  prisma.staffAdminAssignment.findMany = async () => [
    { adminRole: 'SECRETAIRE_COMPTABLE', schoolLevelCode: 'ALL', isActive: true, staff: { firstName: 'Narcisse Boris', lastName: 'DOUGLA KOSSI', phone: '+2290194172725' } },
  ];
  const allAssign = await resolver.resolve({ tenantId: TENANT, module: 'students', schoolLevelId: LEVELS.PRI.id });
  expect('affectation ALL acceptée pour PRI (Narcisse)', name(allAssign), 'Narcisse Boris DOUGLA KOSSI');

  console.log(ok ? '\n=== TOUS LES TESTS PASSENT ===' : '\n=== ÉCHECS ===');
  process.exit(ok ? 0 : 1);
})();
