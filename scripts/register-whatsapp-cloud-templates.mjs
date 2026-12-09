#!/usr/bin/env node
/* eslint-disable no-console */
/**
 * ═══════════════════════════════════════════════════════════════════════════
 * RE-REGISTRATION DES TEMPLATES WHATSAPP CLOUD CHEZ META
 * ═══════════════════════════════════════════════════════════════════════════
 * Contexte (retour promoteur 2026-12-09 — politesse des messages parents) :
 * les envois Cloud partent en `type: 'template'` → le TEXTE vient du modèle
 * APPROUVÉ chez Meta, pas du catalogue local. Le catalogue
 * apps/api-server/src/communication/services/whatsapp-cloud-templates.ts a
 * été mis à jour (« Bonjour Monsieur/Madame, ») y compris dans
 * metaCreationPayload — CE SCRIPT soumet ces payloads à Meta.
 *
 * Prérequis :
 *   • WHATSAPP_ACCESS_TOKEN (token système WhatsApp Business)
 *   • WHATSAPP_WABA_ID (identifiant WABA)
 *   • typescript installé (transpile du catalogue TS) :
 *       cd apps/api-server && npm i typescript --no-save
 *
 * Usage (depuis la racine du dépôt) :
 *   node scripts/register-whatsapp-cloud-templates.mjs --list
 *   node scripts/register-whatsapp-cloud-templates.mjs --submit
 *   node scripts/register-whatsapp-cloud-templates.mjs --delete bulletin_disponible
 *
 * ⚠️ RÈGLES META (important) :
 *   • Un template APPROUVÉ ne peut pas être édité en changeant le corps via
 *     une simple resubmission du même nom : Meta rejette avec
 *     « Template name already exists » (code 132000).
 *   • Chemin recommandé pour changer le CORPS :
 *       1) soumettre un NOUVEAU nom (ex. bulletin_disponible_v2) via --submit ;
 *       2) attendre l'approbation (review ≤ 24 h généralement) ;
 *       3) basculer metaName dans whatsapp-cloud-templates.ts ;
 *       4) (optionnel) supprimer l'ancien via --delete bulletin_disponible.
 *   • Chaque envoi template coûte 1 crédit (cf. whatsapp-quota.service).
 * ═══════════════════════════════════════════════════════════════════════════
 */
import { readFileSync, existsSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const REPO = join(dirname(fileURLToPath(import.meta.url)), '..');
const CATALOGUE_TS = join(
  REPO,
  'apps/api-server/src/communication/services/whatsapp-cloud-templates.ts',
);

const require = createRequire(import.meta.url);

function loadTypescript() {
  const candidates = [
    join(REPO, 'apps/api-server/node_modules/typescript'),
    join(REPO, 'node_modules/typescript'),
    'typescript',
  ];
  for (const c of candidates) {
    try {
      return require(c);
    } catch {
      /* suivant */
    }
  }
  console.error(
    "❌ typescript introuvable. Installez-le : cd apps/api-server && npm i typescript --no-save",
  );
  process.exit(1);
}

function loadCatalogue() {
  const ts = loadTypescript();
  const src = readFileSync(CATALOGUE_TS, 'utf8');
  const js = ts.transpileModule(src, {
    compilerOptions: { target: ts.ScriptTarget.ES2021, module: ts.ModuleKind.CommonJS },
  }).outputText;
  // Évaluer le module transpilé dans un contexte minimal.
  const module_ = { exports: {} };
  const fn = new Function('exports', 'module', 'require', js);
  fn(module_.exports, module_, require);
  const catalogue =
    module_.exports.WHATSAPP_CLOUD_TEMPLATES ??
    module_.exports.CLOUD_TEMPLATES ??
    module_.exports.default;
  if (!Array.isArray(catalogue)) {
    console.error(
      '❌ Catalogue introuvable (export attendu : CLOUD_TEMPLATES). Vérifiez whatsapp-cloud-templates.ts.',
    );
    process.exit(1);
  }
  return catalogue;
}

function apiEnv() {
  const token = process.env.WHATSAPP_ACCESS_TOKEN || '';
  const wabaId = process.env.WHATSAPP_WABA_ID || '';
  if (!token || !wabaId) {
    console.error(
      '❌ WHATSAPP_ACCESS_TOKEN et WHATSAPP_WABA_ID requis (même .env que l’API).',
    );
    process.exit(1);
  }
  return { token, wabaId };
}

async function graph(path, { method = 'GET', body } = {}) {
  const { token, wabaId } = apiEnv();
  const version = process.env.WHATSAPP_API_VERSION || 'v21.0';
  const res = await fetch(`https://graph.facebook.com/${version}/${path}`, {
    method,
    headers: {
      Authorization: `Bearer ${token}`,
      'Content-Type': 'application/json',
    },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let json;
  try {
    json = JSON.parse(text);
  } catch {
    json = { raw: text };
  }
  return { ok: res.ok, status: res.status, json };
}

function printTemplate(t) {
  console.log(`\n• ${t.metaName} (${t.templateKey}, ${t.language}, ${t.category})`);
  console.log(`  corps : ${t.bodyText}`);
  console.log(`  variables : ${t.variableNames.join(', ')}`);
  console.log(`  exemples : ${t.example.join(' | ')}`);
}

async function main() {
  const arg = process.argv[2] || '--help';
  const catalogue = loadCatalogue();

  if (arg === '--list') {
    console.log(`Catalogue local : ${catalogue.length} templates Cloud\n`);
    for (const t of catalogue) printTemplate(t);
    const { ok, json } = await graph(`${apiEnv().wabaId}/message_templates?limit=100`);
    if (!ok) {
      console.error(`\n❌ Liste Meta échouée (${JSON.stringify(json).slice(0, 300)})`);
      process.exit(1);
    }
    console.log('\n── Templates chez Meta ──');
    for (const m of json.data ?? []) {
      console.log(`• ${m.name} — statut: ${m.status}, catégorie: ${m.category}`);
    }
    return;
  }

  if (arg === '--submit') {
    console.log(`Soumission de ${catalogue.length} payloads (POST /message_templates)…\n`);
    let okCount = 0;
    for (const t of catalogue) {
      const { ok, json } = await graph(
        `${apiEnv().wabaId}/message_templates`,
        { method: 'POST', body: t.metaCreationPayload },
      );
      if (ok) {
        okCount += 1;
        console.log(`✅ ${t.metaName} — soumis (id: ${json.id ?? 'n/a'}, statut: ${json.status ?? 'PENDING'})`);
      } else {
        const code = json?.error?.code;
        const msg = json?.error?.message ?? JSON.stringify(json).slice(0, 200);
        console.error(`❌ ${t.metaName} — code ${code ?? '?'} : ${msg}`);
        if (code === 132000) {
          console.error(
            `   → nom déjà pris : soumettez ${t.metaName}_v2 (voir en-tête du script),\n` +
              '     puis basculez metaName dans le catalogue après approbation.',
          );
        }
      }
    }
    console.log(`\nTerminé : ${okCount}/${catalogue.length} soumis.`);
    console.log('Vérifiez l’approbation : node scripts/register-whatsapp-cloud-templates.mjs --list');
    return;
  }

  if (arg === '--delete') {
    const name = process.argv[3];
    if (!name) {
      console.error('Usage : --delete <metaName>');
      process.exit(1);
    }
    const { ok, json } = await graph(
      `${apiEnv().wabaId}/message_templates?name=${encodeURIComponent(name)}`,
      { method: 'DELETE' },
    );
    console.log(ok ? `✅ ${name} supprimé` : `❌ échec : ${JSON.stringify(json).slice(0, 300)}`);
    return;
  }

  console.log(
    'Usage :\n' +
      '  --list                catalogue local + statut Meta\n' +
      "  --submit              soumet tous les metaCreationPayload (politesse incluse)\n" +
      '  --delete <metaName>   supprime un template chez Meta\n',
  );
}

main().catch((e) => {
  console.error('❌', e?.message ?? e);
  process.exit(1);
});
