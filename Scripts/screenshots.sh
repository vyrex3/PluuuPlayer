#!/bin/bash
# Baut die App für den Simulator und fotografiert die Ansichten mit Beispielinhalten.
# Aufruf: Scripts/screenshots.sh iOS|tvOS   (Ergebnis in screenshots/)
set -euo pipefail

platform=$1
case $platform in
  iOS) sdk=iphonesimulator devices=("iPhone:iPhone [0-9]+ Pro \(" "iPad:iPad Pro") ;;
  tvOS) sdk=appletvsimulator devices=("AppleTV:Apple TV 4K") ;;
  *) echo "Unbekannte Plattform: $platform" >&2; exit 2 ;;
esac

# Ansicht:Stil
shots=(home:cartoon home:anime home:modern home:retro home:cinema detail:cartoon detail:anime series:cartoon series:modern
  libraries:cartoon search:cartoon design:cartoon player:anime settings:cartoon login:cartoon)

say() { echo "$(date +%T) $*"; }
# limit SEKUNDEN BEFEHL...: bricht hängende Simulator-Befehle ab, macOS hat kein `timeout`.
limit() { perl -e 'alarm shift; exec @ARGV or die "$!"' "$@"; }

say "Baue für den Simulator"
xcodebuild build \
  -project PluuuPlayer.xcodeproj \
  -scheme "PluuuPlayer-$platform" \
  -configuration Debug \
  -destination "generic/platform=$platform Simulator" \
  -derivedDataPath build-simulator \
  -skipMacroValidation -skipPackagePluginValidation \
  ONLY_ACTIVE_ARCH=NO ARCHS=arm64 CODE_SIGN_IDENTITY=- \
  > screenshots.log 2>&1 || { grep -E "error:" screenshots.log | sort -u | head -60; tail -20 screenshots.log; exit 1; }

app="build-simulator/Build/Products/Debug-$sdk/PluuuPlayer.app"
bundle=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$app/Info.plist")
mkdir -p screenshots

for device in "${devices[@]}"; do
  name=${device%%:*}
  udid=$(xcrun simctl list devices available | grep -E "${device#*:}" | head -1 | grep -oE "[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}")
  say "$name startet ($udid)"
  limit 300 xcrun simctl bootstatus "$udid" -b | tail -1
  limit 120 xcrun simctl install "$udid" "$app"
  for shot in "${shots[@]}"; do
    screen=${shot%%:*} style=${shot#*:}
    limit 60 xcrun simctl launch --terminate-running-process "$udid" "$bundle" -demo "$screen" -style "$style" >/dev/null \
      || { say "$name $shot: Start fehlgeschlagen"; continue; }
    sleep 5
    limit 30 xcrun simctl io "$udid" screenshot "screenshots/$name-$screen-$style.png" >/dev/null 2>&1 \
      && say "$name $shot" || say "$name $shot: kein Bild"
  done
  limit 60 xcrun simctl shutdown "$udid" || true
done
ls screenshots
