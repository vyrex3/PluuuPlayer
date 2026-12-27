#!/bin/bash
# Wartet unter Windows (Git Bash) auf einen Cloud-Build und lädt IPA, Screenshots oder Fehlerprotokoll nach Builds/<Run-ID>.
# Aufruf: bash Scripts/wait-build.sh <Run-ID>
GH="/c/Program Files/GitHub CLI/gh.exe"; R=vyrex3x/PluuuPlayer; ID=$1; D="Builds/$ID"
# Bricht die Verbindung kurz ab, endet `watch` zu früh. Deshalb zählt erst ein bestätigtes "completed".
for _ in $(seq 60); do
  "$GH" run watch "$ID" --repo $R --interval 15 > /dev/null 2>&1
  [ "$("$GH" run view "$ID" --repo $R --json status --jq .status 2>/dev/null)" = completed ] && break
  sleep 15
done
"$GH" run view "$ID" --repo $R --json conclusion,jobs --jq '.conclusion, (.jobs[]|"\(.name): \(.conclusion)")'
for _ in 1 2 3 4; do
  rm -rf "$D"; mkdir -p "$D"
  "$GH" run download "$ID" --repo $R -D "$D" > /dev/null && break
  sleep 5
done
find "$D" -type f
L=$(find "$D" -name build.log | head -1)
[ -n "$L" ] && grep -hE "error:" "$L" | sort -u | cut -c1-340 | head -50
"$GH" run view "$ID" --repo $R --log-failed 2>/dev/null | grep -E "error:|FAILED" | sort -u | cut -c1-300 | head -30
exit 0
