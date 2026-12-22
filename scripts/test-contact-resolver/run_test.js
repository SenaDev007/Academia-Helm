/**
 * Test du resolver de contact WhatsApp ET du service de notification des
 * identifiants parents avec les DONNÉES RÉELLES du tenant CSP Mon Avenir
 * Plus N'Dali (diagnostic prod du 23/12/2026) + les scénarios du retour
 * promoteur du 23/12 (numéro figé au primaire).
 *
 * Attendu :
 *   élève MATERNELLE/PRIMAIRE (students) → Sanni TABE (+2290197593162,
 *     COMPTABLE MAT_PRI) — PLUS JAMAIS Narcisse (secrétariat secondaire) ;
 *   élève SECONDAIRE (students) → Narcisse (+2290194172725, SECRETAIRE_COMPTABLE SEC) ;
 *   studentId fourni → le niveau de CET élève gagne (même procédé que les
 *     reçus/bulletins), l'indice schoolLevelId périmé est ignoré ;
 *   famille 1er enfant primaire + envoi pour l'enfant secondaire → numéro
 *     SECONDAIRE (bug rapporté : tout passait au primaire) ;
 *   niveau inconnu → générique NON contradict (Narcisse).
 *
 * Usage : node scripts/test-contact-resolver/run_test.js
 * (build d'abord : bash scripts/test-contact-resolver/setup_build.sh)
 */
const { WhatsAppContactResolverService } =
  require('./build/dist/communication/services/resolver.js');
const { ParentAccountNotificationService } =
  require('./build/dist/students/services/parent-account-notification.service.js');
const { resolvePlayStoreUrl } =
  require('./build/dist/common/utils/app-links.js');
const { WHATSAPP_CLOUD_TEMPLATES, buildCloudSendComponents, getCloudTemplate } =
  require('./build/dist/communication/services/whatsapp-cloud-templates.js');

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

/* ── Famille réelle du scénario bug : 1er enfant lié = PRIMAIRE (isPrimary),
      second enfant = SECONDAIRE. L'envoi d'identifiants ciblant l'enfant
      secondaire doit afficher le secrétariat SECONDAIRE. ── */
const GUARDIAN_FAMILLE = {
  id: 'gd-famille-1',
  firstName: 'Parent', lastName: 'FAMILLE',
  phone: '+2290195722234', email: null, userId: 'u-parent-1',
  studentGuardians: [
    { isPrimary: true, student: { id: 'eleve-pri-1', firstName: 'Awa', lastName: 'FAMILLE', schoolLevelId: LEVELS.PRI.id } },
    { isPrimary: false, student: { id: 'eleve-sec-1', firstName: 'Karim', lastName: 'FAMILLE', schoolLevelId: LEVELS.SEC.id } },
  ],
};

/* État mutable des mocks Prisma (ajusté par les tests). */
let studentById = {};   // id → { schoolLevelId, schoolLevel } | null
let guardianById = { 'gd-famille-1': GUARDIAN_FAMILLE };

/* ── Prisma mock (mêmes formes de requête que le resolver et le service) ── */
const prisma = {
  student: {
    findUnique: async ({ where }) =>
      where && where.id && Object.prototype.hasOwnProperty.call(studentById, where.id)
        ? studentById[where.id] : null,
  },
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
  guardian: { findFirst: async ({ where }) => guardianById[where.id] || null },
  tenant: { findUnique: async () => ({ slug: 'cspeb', subdomain: 'cspeb', name: 'CSP Mon Avenir Plus NDali' }) },
  tenantIdentityProfile: { findFirst: async () => null },
  whatsappTemplate: { findUnique: async () => ({ metaStatus: 'APPROVED' }) },
  whatsappLog: { create: async (d) => d },
  studentGuardian: { create: async (d) => d },
};
const phoneSvc = {
  resolveTenantCountryIso: async () => 'BJ',
  normalize: (raw) => {
    const digits = String(raw).replace(/\D/g, '');
    return { ok: true, e164: digits.startsWith('229') ? `+${digits}` : `+229${digits}` };
  },
};

const resolver = new WhatsAppContactResolverService(prisma, phoneSvc);

/* Espion du service Cloud : capture les params ET chaîne le VRAI resolver
   exactement comme WhatsAppCloudService.send (CONTACT_AWARE_MODULES). */
let lastCloudSend = null;
const cloudSvc = {
  send: async (params) => {
    lastCloudSend = params;
    if (['finance', 'students', 'exams', 'hr'].includes(params.module)) {
      const contact = await resolver.resolve({
        tenantId: params.tenantId,
        module: params.module,
        studentId: params.contactContext?.studentId,
        schoolLevelId: params.contactContext?.schoolLevelId,
      });
      lastCloudSend.__resolvedContact = contact;
    }
    return { success: true, status: 'QUEUED' };
  },
};
const noopSvc = {};
const svc = new ParentAccountNotificationService(
  prisma, noopSvc, noopSvc, cloudSvc, noopSvc, noopSvc,
  { get: () => null }, noopSvc,
);

let ok = true;
let n = 0;
function expect(name, got, wanted) {
  const pass = String(got) === String(wanted);
  console.log(`${pass ? 'PASS' : 'FAIL'} — ${name}  [got: ${got}${pass ? '' : ' / attendu: ' + wanted}]`);
  if (!pass) ok = false;
  n++;
}
const name = (r) => (r ? r.contactName : 'null');
const src = (r) => (r ? r.source : 'null');

(async () => {
  console.log('── A. Resolver : procédé bulletins/reçus (données réelles du tenant) ──');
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

  console.log('── B. Resolver : l ÉLÈVE est la source de vérité (retour promoteur 23/12) ──');
  // L'élève GAGNE sur un indice schoolLevelId périmé (cause du numéro figé).
  studentById = { 'eleve-sec-1': { schoolLevelId: LEVELS.SEC.id, schoolLevel: LEVELS.SEC } };
  const pri2 = await resolver.resolve({ tenantId: TENANT, module: 'students', studentId: 'eleve-sec-1', schoolLevelId: LEVELS.PRI.id });
  expect('studentId SECONDAIRE + indice périmé PRIMAIRE → Narcisse (l\'élève gagne)', name(pri2), 'Narcisse Boris DOUGLA KOSSI');

  studentById = { 'eleve-mat-1': { schoolLevelId: LEVELS.MAT.id, schoolLevel: LEVELS.MAT } };
  const sec2 = await resolver.resolve({ tenantId: TENANT, module: 'students', studentId: 'eleve-mat-1', schoolLevelId: LEVELS.SEC.id });
  expect('studentId MATERNELLE + indice périmé SECONDAIRE → Sanni TABE', name(sec2), 'Sanni TABE');

  studentById = { 'eleve-sans-niveau': { schoolLevelId: null, schoolLevel: null } };
  const noLevelStu = await resolver.resolve({ tenantId: TENANT, module: 'students', studentId: 'eleve-sans-niveau', schoolLevelId: LEVELS.PRI.id });
  expect('studentId SANS niveau → repli sur l\'indice explicite → Sanni TABE', name(noLevelStu), 'Sanni TABE');

  studentById = {};
  const viaStudent = await resolver.resolve({
    tenantId: TENANT, module: 'students', studentId: 'eleve-x',
  });
  // élève introuvable + aucun indice → niveau inconnu → générique non contradict
  expect('studentId introuvable → niveau inconnu → générique non contradict (Narcisse)', name(viaStudent), 'Narcisse Boris DOUGLA KOSSI');

  console.log('── C. APPELANT identifiants parents : niveau de l ÉLÈVE VISÉ (bug « figé primaire ») ──');
  studentById = { 'eleve-sec-1': { schoolLevelId: LEVELS.SEC.id, schoolLevel: LEVELS.SEC } };

  // Le cas EXACT rapporté : 1er enfant lié = primaire, envoi pour l'enfant secondaire.
  const rep1 = await svc.sendAccountCredentials({
    tenantId: TENANT, guardianId: 'gd-famille-1', studentId: 'eleve-sec-1',
    channels: ['whatsapp'], password: 'soleil42',
  });
  expect('envoi WhatsApp OK', rep1?.whatsapp?.status, 'sent');
  expect('  contactContext.schoolLevelId = niveau de l\'enfant VISÉ (sec)', lastCloudSend?.contactContext?.schoolLevelId, LEVELS.SEC.id);
  expect('  contactContext.studentId = enfant visé', lastCloudSend?.contactContext?.studentId, 'eleve-sec-1');
  expect('  BOUT EN BOUT : contact résolu = Narcisse (SECONDAIRE) — PAS Sanni',
    name(lastCloudSend.__resolvedContact), 'Narcisse Boris DOUGLA KOSSI');
  expect('  template = v3 (bascule APPROVED)', lastCloudSend?.templateKey, 'compte_parent_identifiants_v3');

  // Cible = 1er enfant (primaire) → primaire.
  await svc.sendAccountCredentials({
    tenantId: TENANT, guardianId: 'gd-famille-1', studentId: 'eleve-pri-1',
    channels: ['whatsapp'], password: 'soleil42',
  });
  expect('envoi pour l\'enfant PRIMAIRE → Sanni TABE', name(lastCloudSend.__resolvedContact), 'Sanni TABE');

  // Sans studentId → 1er enfant lié (comportement historique conservé).
  await svc.sendAccountCredentials({
    tenantId: TENANT, guardianId: 'gd-famille-1',
    channels: ['whatsapp'], password: 'soleil42',
  });
  expect('sans studentId → 1er enfant lié (primaire) → Sanni TABE', name(lastCloudSend.__resolvedContact), 'Sanni TABE');

  // Cible absente en DB → contactSchoolLevelId undefined, resolver suit studentId → niveau inconnu.
  await svc.sendAccountCredentials({
    tenantId: TENANT, guardianId: 'gd-famille-1', studentId: 'eleve-inconnu',
    channels: ['whatsapp'], password: 'soleil42',
  });
  expect('studentId absent en DB → schoolLevelId non fabriqué', String(lastCloudSend?.contactContext?.schoolLevelId === undefined), 'true');

  console.log('── D. Niveau inconnu + lien Play Store ──');
  studentById = {};
  const noLevel = await resolver.resolve({ tenantId: TENANT, module: 'students' });
  expect('niveau inconnu → générique non contradict (Narcisse)', name(noLevel), 'Narcisse Boris DOUGLA KOSSI');

  // Lien Play Store : variable d'environnement PRIME, sinon lien officiel.
  delete process.env.PLAY_STORE_URL;
  delete process.env.NEXT_PUBLIC_PLAY_STORE_URL;
  expect('sans variable → lien Play Store OFFICIEL de l\'app (jamais /downloads)',
    resolvePlayStoreUrl(), 'https://play.google.com/store/apps/details?id=com.yehiortech.academiahelm');
  process.env.PLAY_STORE_URL = 'https://play.google.com/store/apps/details?id=com.ecole.test';
  expect('avec PLAY_STORE_URL → la variable prime (test fermé du promoteur)',
    resolvePlayStoreUrl(), 'https://play.google.com/store/apps/details?id=com.ecole.test');
  delete process.env.PLAY_STORE_URL;

  // Scénario alternatif : école AVEC user générique SANS affectation RH
  console.log('── E. Écoles SANS affectations RH (genericité SaaS) ──');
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

  // École avec un SEUL secrétariat niveau-spécifié secondaire : un élève
  // secondaire le reçoit, un élève primaire NE le reçoit PAS (jamais hors niveau).
  prisma.staffAdminAssignment.findMany = async () => [];
  prisma.user.findMany = async () => [
    { firstName: 'Narcisse Boris', lastName: 'DOUGLA KOSSI', role: 'SECRETAIRE_COMPTABLE_SEC', status: 'active' },
  ];
  const secOnlyForSec = await resolver.resolve({ tenantId: TENANT, module: 'students', schoolLevelId: LEVELS.SEC.id });
  expect('école SaaS : rôle *_SEC reçoit l\'élève secondaire (Narcisse)', name(secOnlyForSec), 'Narcisse Boris DOUGLA KOSSI');
  const secOnlyForPri = await resolver.resolve({ tenantId: TENANT, module: 'students', schoolLevelId: LEVELS.PRI.id });
  expect('école SaaS : rôle *_SEC JAMAIS pour un élève primaire (null → numéro école)', name(secOnlyForPri), 'null');

  console.log('── F. Payload SEND Cloud : fix Meta #132018 (bouton URL sans variable) ──');
  // L'envoi RÉEL du 23/12 18:47 (Mariam BARASSOUNON / Soulémou ADAMOU) a échoué
  // #132018 : le builder envoyait un paramètre de bouton pour la v3 dont le
  // bouton URL est FIXE (https://academiahelm.com/dl, hasVariable:false).
  const v3 = getCloudTemplate('compte_parent_identifiants_v3');
  const compsV3 = buildCloudSendComponents(v3, {
    parent_name: 'Mariam BARASSOUNON', eleve: 'Soulémou ADAMOU',
    school_name: "CSP Mon Avenir Plus N'Dali",
    school_whatsapp_link: 'https://wa.me/2290197593162', school_phone_number: '+2290197593162',
  }, 'cspeb');
  const hasButtonV3 = compsV3.some((c) => c.type === 'button');
  expect('v3 (bouton URL FIXE /dl) → AUCUN composant button (#132018 réglé)', String(hasButtonV3), 'false');
  const bodyV3 = compsV3.find((c) => c.type === 'body');
  expect('  v3 → 5 paramètres de corps', String(bodyV3?.parameters?.length), '5');
  expect('  v3 → aucun paramètre vide (#132018 aussi causé par les vides)',
    String(bodyV3?.parameters?.every((p) => (p.text || '').length > 0)), 'true');
  expect('  v3 → aucun composant header (header statique sans variable)', String(compsV3.some((c) => c.type === 'header')), 'false');

  // Modèle historique à bouton VARIABLE : le paramètre sous-domaine reste requis.
  const v2 = getCloudTemplate('compte_parent_identifiants');
  const compsV2 = buildCloudSendComponents(v2, {
    parent_name: 'Test', eleve: 'Élève Test', school_name: 'École',
    school_whatsapp_link: 'https://wa.me/2290000000000', school_phone_number: '+229 00 00 00 00',
  }, 'cspeb');
  const btnV2 = compsV2.find((c) => c.type === 'button');
  expect('v2 (bouton /s/{{1}}) → composant button CONSERVÉ (sous-domaine)', String(!!btnV2), 'true');
  expect('  v2 → paramètre = sous-domaine', String(btnV2?.parameters?.[0]?.text), 'cspeb');
  expect('  v2 → sub_type url, index 0', `${btnV2?.sub_type}/${btnV2?.index}`, 'url/0');

  // Cohérence du registre ENTIER : bouton à variable → param requis ; bouton
  // fixe → aucun param. (Règle Meta : jamais de paramètre sur un bouton fixe.)
  let registryOk = true;
  for (const t of WHATSAPP_CLOUD_TEMPLATES) {
    if (!t.buttonUrl) continue; // modèle sans bouton
    const isVariableButton = /\{\{\s*\d+\s*\}\}/.test(t.buttonUrl);
    const comps = buildCloudSendComponents(t, {}, 'sub');
    const hasBtn = comps.some((c) => c.type === 'button');
    if (hasBtn !== isVariableButton) { registryOk = false; console.log('   ⚠ incohérence:', t.templateKey, t.buttonUrl); }
  }
  expect(`registre entier cohérent (${WHATSAPP_CLOUD_TEMPLATES.length} templates)`, String(registryOk), 'true');

  console.log(ok ? `\n=== ${n}/${n} TESTS PASSENT ===` : `\n=== ÉCHECS ===`);
  process.exit(ok ? 0 : 1);
})();
