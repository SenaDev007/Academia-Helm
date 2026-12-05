#!/bin/bash
# Batch 211 — polling du déploiement Railway (API) : attendre 1.0.74 / 40493c0
TARGET_VER="1.0.74"
TARGET_COMMIT="40493c0"
for i in $(seq 1 60); do
  H=$(curl -s -m 15 https://api.academiahelm.com/health 2>/dev/null)
  VER=$(echo "$H" | python3 -c "import sys,json;print(json.load(sys.stdin).get('version',''))" 2>/dev/null)
  COM=$(echo "$H" | python3 -c "import sys,json;print(json.load(sys.stdin).get('commit',''))" 2>/dev/null)
  UP=$(echo "$H" | python3 -c "import sys,json;d=json.load(sys.stdin);print(d.get('uptime','?'))" 2>/dev/null)
  echo "[$i] version=$VER commit=$COM uptime=$UP"
  if [ "$VER" = "$TARGET_VER" ] && [ "$COM" = "$TARGET_COMMIT" ]; then
    echo "✅ DÉPLOYÉ : $TARGET_VER / $TARGET_COMMIT"
    exit 0
  fi
  sleep 20
done
echo "❌ timeout — vérifier Railway"
exit 1
