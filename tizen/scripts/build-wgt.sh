#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/dist"
mkdir -p "$OUT"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp "$ROOT/config.xml" "$ROOT/icon.png" "$STAGE/"
cp -R "$ROOT/app" "$STAGE/app"
# Unsigned widget package. Sign later with Tizen Studio / Tizen CLI if needed.
( cd "$STAGE" && zip -r -X "$OUT/PluuuPlayer-0.23.1.wgt" config.xml icon.png app >/dev/null )
echo "Wrote $OUT/PluuuPlayer-0.23.1.wgt"
ls -la "$OUT/PluuuPlayer-0.23.1.wgt"
