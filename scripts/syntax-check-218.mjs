// Syntax check LOT 218 — fichiers modifiés (auth.service.ts, portal-auth.service.ts)
import { readFileSync } from 'fs';
import { parse } from '@babel/parser';

const files = [
  '/home/z/my-project/academia-helm/apps/api-server/src/auth/auth.service.ts',
  '/home/z/my-project/academia-helm/apps/api-server/src/portal/services/portal-auth.service.ts',
];

let bad = 0;
for (const f of files) {
  const code = readFileSync(f, 'utf8');
  try {
    parse(code, {
      sourceType: 'module',
      plugins: ['typescript', 'decorators-legacy', 'classProperties', 'objectRestSpread'],
      errorRecovery: false,
    });
    console.log(`OK: ${f}`);
  } catch (e) {
    bad++;
    console.log(`SYNTAX ERROR in ${f}:${e.loc?.line || '?'} — ${e.message}`);
  }
}
console.log(bad === 0 ? 'ALL SYNTAX OK' : `${bad} file(s) BAD`);
process.exit(bad === 0 ? 0 : 1);
