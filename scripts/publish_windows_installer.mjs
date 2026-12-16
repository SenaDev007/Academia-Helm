#!/usr/bin/env node
// ═══════════════════════════════════════════════════════════════════════════
// ⭐ 2026-12-14 — PUBLICATION DU CANAL « FLUTTER WINDOWS » (mise à jour
// in-app) — demande promoteur : « setup généré dynamiquement à chaque mise
// à jour, notification in-app, téléchargement depuis l'application ».
//
// Usage (après windows/build_installer.ps1) :
//   node scripts/publish_windows_installer.mjs [--push]
//
// Ce script :
//   1. lit apps/mobile_flutter/windows/installer/latest-flutter.json
//      (émis par build_installer.ps1 : version, build, url, sha256,
//      sizeBytes, pubDate, notes — setup « Academia Helm Setup <v>.exe ») ;
//   2. copie le setup.exe vers
//      apps/web-app/public/desktop/flutter/x86_64/files/<fichier> ;
//   3. écrit apps/web-app/public/desktop/flutter/x86_64/latest.json
//      (le manifeste consulté par l'app — servie no-store par le site,
//      cf. next.config.js headers) ;
//   4. écrit apps/web-app/public/desktop/latest-metadata.json
//      (métadonnées de la page /desktop/download.html : version, taille,
//      SHA-256, date, badge signature) ;
//   5. option --push : commit + push (le site se redéploie → Vercel →
//      releases.academiahelm.com) ; sinon, imprime les commandes git.
//
// Purge : les anciens setups (> 3) sont supprimés pour garder le dépôt léger.
// ═══════════════════════════════════════════════════════════════════════════

import { readFileSync, writeFileSync, copyFileSync, readdirSync, unlinkSync, mkdirSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { execSync } from 'node:child_process';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const installerDir = join(root, 'apps/mobile_flutter/windows/installer');
const manifestPath = join(installerDir, 'latest-flutter.json');
const destDir = join(root, 'apps/web-app/public/desktop/flutter/x86_64');
const filesDir = join(destDir, 'files');

const manifest = JSON.parse(readFileSync(manifestPath, 'utf8'));
if (!manifest.version || !manifest.url || !manifest.sha256) {
  console.error('✗ latest-flutter.json incomplet — lance d’abord windows/build_installer.ps1');
  process.exit(1);
}
const fileName = manifest.url.split('/').pop();
const exeSource = join(installerDir, fileName);

mkdirSync(filesDir, { recursive: true });
copyFileSync(exeSource, join(filesDir, fileName));
writeFileSync(join(destDir, 'latest.json'), JSON.stringify(manifest, null, 2) + '\n');

// Purge des anciens setups (garde les 3 plus récents) — compatible
// ancien nom (academia-helm_<v>_x64-setup.exe) et nouveau nom
// (« Academia Helm Setup <v>.exe »).
const keep = new Set([fileName]);
const existing = readdirSync(filesDir)
  .filter((f) => f.toLowerCase().endsWith('.exe'))
  .map((f) => ({ f, v: f.match(/(\d+\.\d+\.\d+)/)?.[1] ?? '0' }))
  .sort((a, b) => b.v.localeCompare(a.v, undefined, { numeric: true }));
for (const { f } of existing.slice(3)) {
  if (!keep.has(f)) {
    unlinkSync(join(filesDir, f));
    console.log('purgé :', f);
  }
}

const version = manifest.version;
console.log(`✓ Setup ${fileName} publié → public/desktop/flutter/x86_64/`);
console.log(`✓ Manifeste latest.json v${version} (sha256 ${String(manifest.sha256).slice(0, 12)}…)`);

// ⭐ 2026-12-16 — Métadonnées pour la page de téléchargement legacy
//    (/desktop/download.html — fetch('latest-metadata.json')).
writeFileSync(
  join(root, 'apps/web-app/public/desktop/latest-metadata.json'),
  JSON.stringify(
    {
      version,
      build: manifest.build ?? '',
      file: fileName,
      url: manifest.url,
      sha256: manifest.sha256 ?? '',
      size_bytes: manifest.sizeBytes ?? 0,
      size_mo: manifest.sizeBytes ? Math.round((manifest.sizeBytes / (1024 * 1024)) * 10) / 10 : '',
      pub_date: manifest.pubDate ?? '',
      signed: manifest.signed === true,
      min_windows: 'Windows 10 (1809), 64 bits',
    },
    null,
    2,
  ) + '\n',
);
console.log('✓ latest-metadata.json publié → public/desktop/ (page de téléchargement)');

if (process.argv.includes('--push')) {
  execSync('git add apps/web-app/public/desktop', { cwd: root, stdio: 'inherit' });
  execSync(`git commit -m "release(windows): setup Flutter ${version} — canal maj in-app (latest.json + exe)"`,
    { cwd: root, stdio: 'inherit' });
  execSync('git push origin main', { cwd: root, stdio: 'inherit' });
  console.log('✓ Poussé — le site se redéploie (Vercel) et l’app détecte la mise à jour.');
} else {
  console.log('→ Pour publier : git add apps/web-app/public/desktop/flutter && git commit && git push');
}
