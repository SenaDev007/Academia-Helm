#!/bin/bash
# Poll du déploiement Railway du batch 213 — attend la version 1.0.76/<commit>
TARGET_VERSION="${1:-1.0.76}"
MAX_WAIT="${2:-900}"  # 15 min max
SECS=0
while [ $SECS -lt $MAX_WAIT ]; do
  V=$(curl -s -m 10 https://api.academiahelm.com/health | python3 -c "import sys,json;d=json.load(sys.stdin);print(d.get('version','?'),d.get('commit',d.get('gitCommit','?')))" 2>/dev/null)
  echo "[$SECS s] /health → $V"
  if echo "$V" | grep -q "$TARGET_VERSION"; then
    echo "DÉPLOYÉ : $V"
    exit 0
  fi
  sleep 30
  SECS=$((SECS+30))
done
echo "TIMEOUT après ${MAX_WAIT}s — dernière version vue : $V"
exit 1
