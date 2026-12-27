#!/bin/bash
# Wartet unter Windows (Git Bash) auf einen Cloud-Build und lädt IPA, Screenshots oder Fehlerprotokoll nach Builds/<Run-ID>.
# Aufruf: bash Scripts/wait-build.sh <Run-ID>
GH="/c/Program Files/GitHub CLI/gh.exe"; R=vyrex3x/JellyPlayer; ID=$1; D="Builds/$ID"
"$GH" run watch "$ID" --repo $R --exit-status --interval 15 > /dev/null 2>&1
"$GH" run view "$ID" --repo $R --json conclusion,jobs --jq '.conclusion, (.jobs[]|"\(.name): \(.conclusion)")'
mkdir -p "$D"; "$GH" run download "$ID" --repo $R -D "$D" 2>&1 | tail -2; find "$D" -type f
L=$(find "$D" -name build.log | head -1)
[ -n "$L" ] && grep -hE "error:" "$L" | sort -u | cut -c1-340 | head -50
"$GH" run view "$ID" --repo $R --log-failed 2>/dev/null | grep -E "error:|FAILED" | sort -u | cut -c1-300 | head -30
exit 0
