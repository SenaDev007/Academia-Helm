// Syntax check LOT 226 — fichiers modifiés (envoi groupé bulletins avec progression)
import { readFileSync } from 'fs';
import { parse } from '@babel/parser';

const filesTs = [
  '/home/z/my-project/academia-helm/apps/api-server/src/modules/exams/bulletins.controller.ts',
  '/home/z/my-project/academia-helm/apps/api-server/src/communication/services/whatsapp-cloud.service.ts',
];

const filesTsx = [
  '/home/z/my-project/academia-helm/apps/web-app/src/app/app/exams/bulletins/page.tsx',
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
console.log(bad === 0 ? 'ALL OK' : `${bad} file(s) with errors`);
process.exit(bad === 0 ? 0 : 1);
