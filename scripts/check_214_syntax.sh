#!/bin/bash
# Batch 214 — vérification syntaxique esbuild des fichiers TS modifiés
# (professeur principal : verbe PUT/PATCH sur classes/:id)
set -u
cd /home/z/my-project/academia-helm
ESBUILD=/tmp/esb/node_modules/.bin/esbuild

FILES=(
  apps/api-server/src/pedagogy/academic-structure-prisma.controller.ts
  apps/web-app/src/app/api/pedagogy/academic-structure/[...path]/route.ts
  apps/web-app/src/components/pedagogy/assignments/AssignmentsWorkspace.tsx
  apps/api-server/src/app.controller.ts
)

FAIL=0
for f in "${FILES[@]}"; do
  if "$ESBUILD" --log-level=error "$f" --outfile=/dev/null > /dev/null 2> /tmp/esb_err_214.txt; then
    echo "OK      $f"
  else
    echo "ÉCHEC   $f"
    cat /tmp/esb_err_214.txt
    FAIL=1
  fi
done
exit $FAIL
