#!/bin/bash
# Batch 213 — vérification syntaxique esbuild des fichiers TS modifiés
# (parse complet : erreurs de syntaxe détectées ; les erreurs de TYPES ne
#  sont pas détectées ici — tsc complet impossible dans le sandbox, connu).
set -u
cd /home/z/my-project/academia-helm
ESBUILD=/home/z/my-project/node_modules/.bin/esbuild

API_FILES=(
  apps/api-server/src/onboarding/services/onboarding.service.ts
  apps/api-server/src/onboarding/annex-onboarding.controller.ts
  apps/api-server/src/onboarding/contract.controller.ts
  apps/api-server/src/onboarding/contract-generation.service.ts
  apps/api-server/src/common/services/document-header.service.ts
  apps/api-server/src/students/student-transfer.service.ts
  apps/api-server/src/main.ts
)
WEB_FILES=(
  apps/web-app/src/components/settings/MultiSchoolSettingsSection.tsx
  apps/web-app/src/components/onboarding/ContractStep.tsx
  apps/web-app/src/components/students/StudentTransferContent.tsx
  apps/web-app/src/components/students/TransferDossierModal.tsx
)

FAIL=0
for f in "${API_FILES[@]}" "${WEB_FILES[@]}"; do
  OUT=$("$ESBUILD" --loader=ts --log-level=error "$f" > /dev/null 2>&1 <<<"" || true)
  # esbuild lit stdin avec <<<"" — mauvais ; on passe le fichier directement :
  if "$ESBUILD" --log-level=error "$f" --outfile=/dev/null > /dev/null 2> /tmp/esb_err.txt; then
    echo "OK      $f"
  else
    echo "ÉCHEC   $f"
    cat /tmp/esb_err.txt
    FAIL=1
  fi
done
exit $FAIL
