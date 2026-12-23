/**
 * ⭐ 231 — Vérification de transpilation des fichiers TS/TSX/Dart modifiés
 * (pattern des sessions précédentes : ts.transpileModule pour TS/TSX).
 */
const ts = require('typescript');
const fs = require('fs');

const ROOT = '/home/z/my-project/academia-helm';

const files = [
  [`${ROOT}/apps/api-server/src/parent-portal/parent-portal.controller.ts`, false],
  [`${ROOT}/apps/api-server/src/students/services/student-dossier.service.ts`, false],
  [`${ROOT}/apps/api-server/src/tenants/tenants.controller.ts`, false],
  [`${ROOT}/apps/api-server/src/settings/services/identity-profile.service.ts`, false],
];

let fail = 0;
for (const [file, tsx] of files) {
  if (!fs.existsSync(file)) {
    console.log('MISSING', file);
    fail++;
    continue;
  }
  const source = fs.readFileSync(file, 'utf8');
  const result = ts.transpileModule(source, {
    compilerOptions: {
      target: ts.ScriptTarget.ES2020,
      module: ts.ModuleKind.CommonJS,
      jsx: tsx ? ts.JsxEmit.React : ts.JsxEmit.Preserve,
      esModuleInterop: true,
    },
    reportDiagnostics: true,
  });
  const errs = (result.diagnostics || []).filter(
    (d) => d.category === ts.DiagnosticCategory.Error,
  );
  if (errs.length) {
    fail++;
    console.log('ERRORS in', file);
    for (const e of errs.slice(0, 6)) {
      const { line, character } = e.file
        ? e.file.getLineAndCharacterOfPosition(e.start)
        : { line: 0, character: 0 };
      console.log(`  L${line + 1}:${character + 1} ${ts.flattenDiagnosticMessageText(e.messageText, ' ')}`);
    }
  } else {
    console.log('OK  ', file.split('/').slice(-2).join('/'));
  }
}
process.exit(fail ? 1 : 0);
