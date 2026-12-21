// Vérification de transpilation du worker WhatsApp modifié (incident 2026-12-21)
const ts = require('/home/z/my-project/node_modules/typescript');
const fs = require('fs');

const files = [
  ['apps/api-server/src/communication/services/whatsapp-worker.service.ts', false],
  ['apps/web-app/src/app/app/exams/bulletins/page.tsx', true],
  ['apps/web-app/src/components/finance/TransactionsContent.tsx', true],
];

let fail = 0;
for (const [f, jsx] of files) {
  const src = fs.readFileSync(f, 'utf8');
  const out = ts.transpileModule(src, {
    compilerOptions: {
      target: ts.ScriptTarget.ES2022,
      module: ts.ModuleKind.Preserve,
      jsx: jsx ? ts.JsxEmit.Preserve : ts.JsxEmit.None,
    },
    reportDiagnostics: true,
    fileName: f,
  });
  const diags = (out.diagnostics || []).filter(d => d.category === 0);
  if (diags.length === 0) {
    console.log('OK   ', f);
  } else {
    fail++;
    console.log('FAIL ', f);
    for (const d of diags) {
      console.log('   →', ts.flattenDiagnosticMessageText(d.messageText, ' '));
    }
  }
}

// Sanity : pas de doublons de déclarations privées dans la classe
const src = fs.readFileSync(files[0][0], 'utf8');
for (const decl of ['private limitCache', 'private async resolveDailyLimit', 'private async governorReleaseAt', 'async drain(', 'private async shouldSendNow']) {
  const n = src.split(decl).length - 1;
  console.log(`${n} × "${decl}"`);
  if (n !== 1) fail++;
}
process.exit(fail ? 1 : 0);
