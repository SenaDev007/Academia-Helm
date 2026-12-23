/**
 * ⭐ 231 — Vérification de transpilation des fichiers TS/TSX modifiés (web).
 */
const ts = require('typescript');
const fs = require('fs');

const ROOT = '/home/z/my-project/academia-helm';
const files = [
  `${ROOT}/apps/web-app/src/app/app/parent/results/page.tsx`,
  `${ROOT}/apps/web-app/src/components/students/StudentDossierContent.tsx`,
];

let fail = 0;
for (const file of files) {
  const source = fs.readFileSync(file, 'utf8');
  const result = ts.transpileModule(source, {
    compilerOptions: {
      target: ts.ScriptTarget.ES2020,
      module: ts.ModuleKind.ESNext,
      jsx: ts.JsxEmit.React,
      esModuleInterop: true,
    },
    reportDiagnostics: true,
  });
  const errs = (result.diagnostics || []).filter(
    (d) => d.category === ts.DiagnosticCategory.Error,
  );
  if (errs.length) {
    fail++;
    console.log('ERRORS in', file.split('/').slice(-2).join('/'));
    for (const e of errs.slice(0, 8)) {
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
