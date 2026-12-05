#!/bin/bash
MAX_S="${1:-900}"
URL="https://api.academiahelm.com/health"
t0=$(date +%s)
while [ $(( $(date +%s) - t0 )) -lt "$MAX_S" ]; do
  body=$(curl -sS -m 8 "$URL" 2>/dev/null)
  v=$(echo "$body" | grep -o '"version":"[^"]*"' | cut -d'"' -f4)
  c=$(echo "$body" | grep -o '"commit":"[^"]*"' | cut -d'"' -f4)
  if [ "$v" = "1.0.71" ] && [ "$c" = "c024603" ]; then
    echo "✅ BUILD 1.0.71 / c024603 EN LIGNE :"; echo "$body" | head -c 300; echo; exit 0
  fi
  echo "⏳ build=$v commit=$c"
  sleep 15
done
echo "⏱️ TIMEOUT"; exit 1
