// Syntax check LOT 223 — fichiers modifiés (convergence des realms d'identifiants)
import { readFileSync } from 'fs';
import { parse } from '@babel/parser';

const filesTs = [
  '/home/z/my-project/academia-helm/apps/api-server/src/common/utils/credential-realms.ts',
  '/home/z/my-project/academia-helm/apps/api-server/src/hr/services/staff-credential.service.ts',
  '/home/z/my-project/academia-helm/apps/api-server/src/hr/staff-prisma.service.ts',
  '/home/z/my-project/academia-helm/apps/api-server/src/hr/staff-prisma.controller.ts',
  '/home/z/my-project/academia-helm/apps/api-server/src/teacher-portal/services/teacher-portal-auth.service.ts',
  '/home/z/my-project/academia-helm/apps/api-server/src/auth/auth.service.ts',
];

const filesTsx = [
  '/home/z/my-project/academia-helm/apps/web-app/src/components/hr/UnifiedAdministrationWorkspace.tsx',
];

let bad = 0;
for (const f of filesTs) {
  const code = readFileSync(f, 'utf8');
  try {
    parse(code, {
      sourceType: 'module',
      plugins: ['typescript', 'decorators-legacy', 'classProperties', 'objectRestSpread'],
      errorRecovery: false,
    });
    console.log(`OK: ${f.split('/').slice(-2).join('/')}`);
  } catch (e) {
    bad++;
    console.log(`SYNTAX ERROR in ${f}:${e.loc?.line || '?'} — ${e.message}`);
  }
}
for (const f of filesTsx) {
  const code = readFileSync(f, 'utf8');
  try {
    parse(code, {
      sourceType: 'module',
      plugins: ['typescript', 'jsx', 'decorators-legacy', 'classProperties', 'objectRestSpread'],
      errorRecovery: false,
    });
    console.log(`OK: ${f.split('/').slice(-2).join('/')}`);
  } catch (e) {
    bad++;
    console.log(`SYNTAX ERROR in ${f}:${e.loc?.line || '?'} — ${e.message}`);
  }
}
console.log(bad === 0 ? 'ALL SYNTAX OK' : `${bad} file(s) BAD`);
process.exit(bad === 0 ? 0 : 1);
