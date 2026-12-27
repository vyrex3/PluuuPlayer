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

# Ansicht:Stil. Auf dem iPhone jeder Stil, auf den anderen Geräten eine Auswahl.
styles=(cartoon anime manga modern glass retro cyber space cinema spooky candy sketch)
few=(home:space series:candy sources:cartoon)
# Auf dem Apple TV zusätzlich helle und dunkle Listen: Dort hebt das System die gewählte Zeile selbst hervor.
tv=(home:cartoon home:space libraries:glass detail:cinema detail:cartoon series:candy search:cartoon sources:cartoon
  sources:cyber settings:cartoon settings:candy design:cartoon player:space trackers:space login:cartoon
  controls:cartoon controls:cyber menu:space)
all=()
for style in "${styles[@]}"; do all+=("home:$style" "detail:$style"); done
all+=(sources:cartoon sources:glass sources:cyber player:candy player:space design:cartoon trackers:cartoon login:cartoon)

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
  shots=("${few[@]}")
  [ "$name" = iPhone ] && shots=("${all[@]}")
  [ "$name" = AppleTV ] && shots=("${tv[@]}")
  for shot in "${shots[@]}"; do
    screen=${shot%%:*} style=${shot#*:}
    # Erst beenden, dann in Ruhe starten: Sonst landet der Apple-TV-Simulator oft auf seinem Startbildschirm.
    limit 30 xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1 || true
    sleep 2
    limit 60 xcrun simctl launch "$udid" "$bundle" -demo "$screen" -style "$style" >/dev/null \
      || { say "$name $shot: Start fehlgeschlagen"; continue; }
    sleep 5
    xcrun simctl spawn "$udid" launchctl list | grep "$bundle" >/dev/null || say "$name $shot: ABGESTÜRZT"
    limit 30 xcrun simctl io "$udid" screenshot "screenshots/$name-$screen-$style.png" >/dev/null 2>&1 \
      && say "$name $shot" || say "$name $shot: kein Bild"
  done
  if [ "$name" = AppleTV ]; then
    # Startbildschirm mit dem App-Symbol
    limit 30 xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1 || true
    sleep 5
    limit 30 xcrun simctl io "$udid" screenshot "screenshots/$name-startbildschirm.png" >/dev/null 2>&1 || true
  fi
  limit 60 xcrun simctl shutdown "$udid" || true
done
# Full HD reicht zum Ansehen und lädt viel schneller.
sips --resampleHeightWidthMax 1920 screenshots/*.png >/dev/null
cp ~/Library/Logs/DiagnosticReports/PluuuPlayer*.ips screenshots/ 2>/dev/null || true
ls screenshots
