// Syntax check — fichiers modifiés (resolver contact niveau + lien Play Store)
import { readFileSync } from 'fs';
import { parse } from '@babel/parser';

const filesTs = [
  '/home/z/my-project/Academia-Helm/apps/api-server/src/communication/services/whatsapp-contact-resolver.service.ts',
  '/home/z/my-project/Academia-Helm/apps/api-server/src/common/utils/app-links.ts',
  '/home/z/my-project/Academia-Helm/apps/api-server/src/communication/services/whatsapp-cloud-templates.ts',
  '/home/z/my-project/Academia-Helm/apps/api-server/src/communication/whatsapp-cloud-webhook.controller.ts',
  '/home/z/my-project/Academia-Helm/apps/api-server/src/students/services/parent-account-notification.service.ts',
  '/home/z/my-project/Academia-Helm/apps/api-server/src/communication/services/whatsapp-cloud.service.ts',
];

const filesTsx = [
  '/home/z/my-project/Academia-Helm/apps/web-app/src/app/dl/route.ts',
  '/home/z/my-project/Academia-Helm/apps/web-app/src/app/api/app-links/route.ts',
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
      plugins: ['typescript', 'decorators-legacy', 'classProperties', 'objectRestSpread'],
      errorRecovery: false,
    });
    console.log(`OK: ${f.split('/').slice(-2).join('/')}`);
  } catch (e) {
    bad++;
    console.log(`SYNTAX ERROR in ${f}:${e.loc?.line || '?'} — ${e.message}`);
  }
}
process.exit(bad > 0 ? 1 : 0);
