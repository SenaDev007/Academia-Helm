#!/usr/bin/env bash
# ============================================================================
# setup_build.sh — harnais de test ISOLÉ pour le resolver de contact WhatsApp
# et le service de notification des identifiants parents.
# Compile (tsc) les 2 fichiers RÉELS du dépôt avec des stubs pour leurs
# dépendances (NestJS, Prisma, services satellites) — aucune base de données.
# Sortie : build/dist/{communication/services/resolver.js, students/services/
#          parent-account-notification.service.js}
# ============================================================================
set -e
ROOT="/home/z/my-project/academia-helm"
SRC="$ROOT/apps/api-server/src"
B="$ROOT/scripts/test-contact-resolver/build"
TSC="/home/z/my-project/node_modules/.bin/tsc"

rm -rf "$B"
mkdir -p "$B/src/communication/services" "$B/src/database" "$B/src/common/context" \
         "$B/src/common/utils" "$B/src/students/services" \
         "$B/node_modules/@nestjs/common" "$B/node_modules/@nestjs/config"

# ── Fichiers RÉELS du dépôt (copiés tels quels) ──
cp "$SRC/communication/services/whatsapp-contact-resolver.service.ts" "$B/src/communication/services/resolver.ts"
cp "$SRC/students/services/parent-account-notification.service.ts" "$B/src/students/services/parent-account-notification.service.ts"
cp "$SRC/common/utils/app-links.ts" "$B/src/common/utils/app-links.ts"
cp "$SRC/communication/services/whatsapp-cloud-templates.ts" "$B/src/communication/services/whatsapp-cloud-templates.ts"

# ── Stubs de dépendances (mêmes chemins relatifs que les imports réels) ──
# Les classes sont indexées [key: string]: any : la DB et les services
# satellites sont remplacés à l'exécution par les mocks de run_test.js.
cat > "$B/src/database/prisma.service.ts" <<'EOF'
/* Stub de test — la DB est mockée dans run_test.js. */
/* eslint-disable */
export class PrismaService {
  [key: string]: any;
}
EOF

cat > "$B/src/communication/services/whatsapp-phone.service.ts" <<'EOF'
/* Stub de test — normalize() est mocké dans run_test.js. */
/* eslint-disable */
export class WhatsappPhoneService {
  [key: string]: any;
}
EOF

cat > "$B/src/communication/services/email.service.ts" <<'EOF'
/* Stub de test. */
/* eslint-disable */
export class EmailService {
  [key: string]: any;
}
EOF

cat > "$B/src/communication/services/whatsapp.service.ts" <<'EOF'
/* Stub de test. */
/* eslint-disable */
export class WhatsAppService {
  [key: string]: any;
}
EOF

cat > "$B/src/communication/services/whatsapp-cloud.service.ts" <<'EOF'
/* Stub de test — send() est remplacé par un espion dans run_test.js. */
/* eslint-disable */
export class WhatsAppCloudService {
  [key: string]: any;
}
EOF

cat > "$B/src/communication/services/sms.service.ts" <<'EOF'
/* Stub de test. */
/* eslint-disable */
export class SmsService {
  [key: string]: any;
}
EOF

cat > "$B/src/communication/services/chat.service.ts" <<'EOF'
/* Stub de test. */
/* eslint-disable */
export class ChatService {
  [key: string]: any;
}
EOF

cat > "$B/src/students/services/parent-user-provisioning.service.ts" <<'EOF'
/* Stub de test. */
/* eslint-disable */
export class ParentUserProvisioningService {
  [key: string]: any;
}
EOF

cat > "$B/src/students/parent-account-email-templates.ts" <<'EOF'
/* Stub de test. */
export function renderParentAccountEmail(_p: any): any {
  return { subject: 'test', html: '<p/>', text: 'test' };
}
EOF

cat > "$B/src/common/context/resolve-level-identity.ts" <<'EOF'
/* Stub de test — identité de niveau non couverte par ces tests. */
export async function resolveLevelIdentityOverlay(..._args: any[]): Promise<any> {
  return null;
}
EOF

# ── Stubs node_modules @nestjs (CJS + déclarations) ──
cat > "$B/node_modules/@nestjs/common/package.json" <<'EOF'
{ "name": "@nestjs/common", "version": "0.0.0-stub", "main": "index.js", "types": "index.d.ts" }
EOF
cat > "$B/node_modules/@nestjs/common/index.js" <<'EOF'
function Injectable() { return (cls) => cls; }
class Logger {
  constructor(_name) {}
  warn() {} error() {} log() {} debug() {}
}
module.exports = { Injectable, Logger };
EOF
cat > "$B/node_modules/@nestjs/common/index.d.ts" <<'EOF'
export declare function Injectable(): ClassDecorator;
export declare class Logger {
  constructor(name?: string);
  warn(message: string): void;
  error(message: string): void;
  log(message: string): void;
  debug(message: string): void;
}
EOF
cat > "$B/node_modules/@nestjs/config/package.json" <<'EOF'
{ "name": "@nestjs/config", "version": "0.0.0-stub", "main": "index.js", "types": "index.d.ts" }
EOF
cat > "$B/node_modules/@nestjs/config/index.js" <<'EOF'
class ConfigService { get(_k) { return null; } }
module.exports = { ConfigService };
EOF
cat > "$B/node_modules/@nestjs/config/index.d.ts" <<'EOF'
export declare class ConfigService {
  get<T = any>(key: string): T | null;
}
EOF

# ── Ajustement test-only du COPIE du service (le dépôt compile en TS 5.3
#    avec strictNullChecks:false ; notre tsc 5.9.3 exige des paramètres tous
#    optionnels après le 1er optionnel — signature identique À L'EXÉCUTION :
#    l'appelant passe toujours les 4 arguments explicitement) ──
python3 - "$B/src/students/services/parent-account-notification.service.ts" <<'PYEOF'
import sys
p = sys.argv[1]
s = open(p).read()
old = """  private buildPlainText(
    parentName?: string,
    studentName: string | undefined,
    credentials: ParentAccountCredentials,
    branding: any,
  ): string {"""
new = """  private buildPlainText(
    parentName?: string | undefined,
    studentName?: string | undefined,
    credentials?: ParentAccountCredentials,
    branding?: any,
  ): string {"""
assert old in s, 'signature buildPlainText introuvable'
open(p, 'w').write(s.replace(old, new))
print('signature buildPlainText ajustée (copie de test)')
PYEOF
# $queryRawUnsafe<any[]> → $queryRawUnsafe (le stub Prisma est any — l'appel
# réel passe un générique TS pur, sans effet à l'exécution)
sed -i 's/\$queryRawUnsafe<\([^>]*\)>/\$queryRawUnsafe/g' \
  "$B/src/students/services/parent-account-notification.service.ts"

# ── tsconfig isolé (flags du dépôt apps/api-server/tsconfig.json) ──
cat > "$B/tsconfig.json" <<'EOF'
{
  "compilerOptions": {
    "module": "commonjs",
    "target": "ES2021",
    "moduleResolution": "node",
    "outDir": "dist",
    "rootDir": "src",
    "experimentalDecorators": true,
    "skipLibCheck": true,
    "strictNullChecks": false,
    "noImplicitAny": false,
    "esModuleInterop": true,
    "allowSyntheticDefaultImports": true,
    "forceConsistentCasingInFileNames": false
  },
  "include": ["src/**/*.ts"]
}
EOF

"$TSC" -p "$B/tsconfig.json"
echo "BUILD OK — $(ls "$B/dist/communication/services" "$B/dist/students/services" 2>/dev/null | tr '\n' ' ')"
