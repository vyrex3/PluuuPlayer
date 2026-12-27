#!/bin/bash
# Baut die App für den Simulator und fotografiert jede Ansicht mit Beispielinhalten.
# Aufruf: Scripts/screenshots.sh iOS|tvOS   (Ergebnis in screenshots/)
set -euo pipefail

platform=$1
case $platform in
  iOS) sdk=iphonesimulator devices=("iPhone:iPhone [0-9]+ Pro \(" "iPad:iPad Pro") ;;
  tvOS) sdk=appletvsimulator devices=("AppleTV:Apple TV 4K") ;;
  *) echo "Unbekannte Plattform: $platform" >&2; exit 2 ;;
esac

xcodebuild build \
  -project PluuuPlayer.xcodeproj \
  -scheme "PluuuPlayer-$platform" \
  -configuration Debug \
  -destination "generic/platform=$platform Simulator" \
  -derivedDataPath build-simulator \
  -skipMacroValidation -skipPackagePluginValidation \
  CODE_SIGN_IDENTITY=- \
  > screenshots.log 2>&1 || { grep -E "error:" screenshots.log | sort -u | head -60; tail -20 screenshots.log; exit 1; }

app="build-simulator/Build/Products/Debug-$sdk/PluuuPlayer.app"
bundle=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$app/Info.plist")
mkdir -p screenshots

for device in "${devices[@]}"; do
  name=${device%%:*}
  udid=$(xcrun simctl list devices available | grep -E "${device#*:}" | head -1 | grep -oE "[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}")
  xcrun simctl bootstatus "$udid" -b >/dev/null
  xcrun simctl install "$udid" "$app"
  for screen in home libraries detail series search design settings login; do
    xcrun simctl launch --terminate-running-process "$udid" "$bundle" -demo "$screen" >/dev/null
    sleep 6
    xcrun simctl io "$udid" screenshot "screenshots/$name-$screen.png"
  done
  xcrun simctl shutdown "$udid"
done
