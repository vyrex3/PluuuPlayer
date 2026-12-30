#!/bin/bash
# Baut die App für den Simulator und fotografiert die Ansichten mit Beispielinhalten.
# Aufruf: Scripts/screenshots.sh iOS|tvOS   (Ergebnis in screenshots/)
# NUR="home:dark guide:cartoon" macht nur diese Bilder und kein Video.
set -euo pipefail

platform=$1
case $platform in
  iOS) sdk=iphonesimulator devices=("iPhone:iPhone [0-9]+ Pro \(" "iPad:iPad Pro") ;;
  tvOS) sdk=appletvsimulator devices=("AppleTV:Apple TV 4K") ;;
  *) echo "Unbekannte Plattform: $platform" >&2; exit 2 ;;
esac

# Ansicht:Stil. Auf dem iPhone jeder Stil, auf den anderen Geräten eine Auswahl.
styles=(cartoon dark ultraDark anime manga modern glass retro cyber space cinema spooky candy sketch)
few=(home:space home:cartoon discover:cartoon figure:cartoon movies:cartoon live:modern guide:cartoon downloads:glass series:candy sources:cartoon characters:anime guide:ultraDark together:dark recordings:dark)
# Auf dem Apple TV zusätzlich helle und dunkle Listen: Dort hebt das System die gewählte Zeile selbst hervor.
tv=(home:cartoon home:space discover:cartoon libraries:glass detail:cinema detail:cartoon series:candy search:cartoon sources:cartoon
  sources:cyber settings:cartoon settings:candy design:cartoon player:space trackers:space login:cartoon
  movies:cartoon anime:anime live:modern guide:cartoon guide:space controls:cartoon controls:cyber menu:space figure:cartoon
  home:dark home:ultraDark guide:ultraDark characters:anime character:anime together:cartoon remote:dark recordings:cartoon program:cartoon)
all=()
for style in "${styles[@]}"; do all+=("home:$style" "detail:$style"); done
all+=(discover:cartoon movies:cartoon series2:modern anime:anime live:modern live:cartoon guide:cartoon guide:modern folders:glass downloads:space downloads:cartoon search:cartoon
  series:candy settings:modern sources:cartoon sources:cyber player:space controls:cartoon menu:cartoon design:cartoon trackers:cartoon login:cartoon figure:cartoon figure:space
  characters:anime characters:ultraDark character:anime together:cartoon together:ultraDark remote:cartoon remote:dark recordings:cartoon program:cartoon guide:ultraDark)

# Die Geräte stehen schon vor dem langen Bauen fest, damit ein fehlendes sofort auffällt.
find_device() { xcrun simctl list devices available | grep -E "$1" | head -1 | grep -oE "[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}"; }
for device in "${devices[@]}"; do
  find_device "${device#*:}" >/dev/null || { echo "Kein Simulator für ${device%%:*}:"; xcrun simctl list devices available; exit 1; }
done

say() { echo "$(date +%T) $*"; }
# limit SEKUNDEN BEFEHL...: bricht hängende Simulator-Befehle ab, macOS hat kein `timeout`.
limit() { perl -e 'alarm shift; exec @ARGV or die "$!"' "$@"; }

# Für das Video mit allen bewegten Hintergründen
[ "$platform" = iOS ] && [ -z "${NUR:-}" ] && { command -v ffmpeg || brew install ffmpeg; } > /dev/null 2>&1 &

# FILM=1: Danach läuft ein echter Film vom Beispielserver, und das Hochskalieren wird dabei umgestellt.
if [ -n "${FILM:-}" ]; then
  {
    command -v ffmpeg || HOMEBREW_NO_AUTO_UPDATE=1 brew install ffmpeg
    mkdir -p film
    ffmpeg -y -loglevel error -f lavfi -i testsrc2=size=1920x1080:rate=24 -f lavfi -i sine=frequency=330 -t 240 -c:v libx264 -preset veryfast -b:v 8M -pix_fmt yuv420p -g 48 -c:a ac3 -ac 6 film/film.mkv
  } > film.log 2>&1 &
  film=$!
fi

say "Baue für den Simulator"
xcodebuild build \
  -project PluuuPlayer.xcodeproj \
  -scheme "PluuuPlayer-$platform" \
  -configuration Debug \
  -destination "generic/platform=$platform Simulator" \
  -derivedDataPath build-simulator \
  -skipMacroValidation -skipPackagePluginValidation \
  ONLY_ACTIVE_ARCH=NO ARCHS=arm64 TRAKT_CLIENT_ID=1 ANILIST_CLIENT_ID=1 CODE_SIGN_IDENTITY=- \
  > screenshots.log 2>&1 || { grep -E "error:" screenshots.log | sort -u | head -60; tail -20 screenshots.log; exit 1; }

app="build-simulator/Build/Products/Debug-$sdk/PluuuPlayer.app"
bundle=$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$app/Info.plist")
mkdir -p screenshots

for device in "${devices[@]}"; do
  name=${device%%:*}
  udid=$(find_device "${device#*:}")
  say "$name startet ($udid)"
  xcrun simctl list devices available | grep -E "^--|$udid" | grep -B1 "$udid" || true
  limit 300 xcrun simctl bootstatus "$udid" -b | tail -1
  limit 120 xcrun simctl install "$udid" "$app"
  shots=("${few[@]}")
  [ "$name" = iPhone ] && shots=("${all[@]}")
  [ "$name" = AppleTV ] && shots=("${tv[@]}")
  if [ -n "${NUR:-}" ]; then read -ra shots <<< "$NUR"; fi
  # Der allererste Start dauert auf einem frischen Simulator viel länger, sonst zeigt das erste Bild nur den Startbildschirm.
  limit 120 xcrun simctl launch "$udid" "$bundle" -demo home -style cartoon >/dev/null || true
  sleep 20
  for shot in "${shots[@]}"; do
    screen=${shot%%:*} style=${shot#*:}
    # Erst beenden, dann in Ruhe starten: Sonst landet der Apple-TV-Simulator oft auf seinem Startbildschirm.
    limit 30 xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1 || true
    sleep 2
    limit 60 xcrun simctl launch "$udid" "$bundle" -demo "$screen" -style "$style" -AppleLocale de_DE >/dev/null \
      || { say "$name $shot: Start fehlgeschlagen"; continue; }
    sleep "${WARTEN:-5}"
    xcrun simctl spawn "$udid" launchctl list | grep "$bundle" >/dev/null || say "$name $shot: ABGESTÜRZT"
    limit 30 xcrun simctl io "$udid" screenshot "screenshots/$name-$screen-$style.png" >/dev/null 2>&1 \
      && say "$name $shot" || say "$name $shot: kein Bild"
  done
  if [ "$name" = iPhone ] && [ -z "${NUR:-}" ]; then
    # Je Stil ein paar Sekunden, danach alle zwölf in einem Bild
    mkdir -p motion
    for style in "${styles[@]}"; do
      limit 30 xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1 || true
      sleep 1
      limit 60 xcrun simctl launch "$udid" "$bundle" -demo home -style "$style" >/dev/null || continue
      sleep 4
      xcrun simctl io "$udid" recordVideo --codec h264 --force "motion/$style.mov" >/dev/null 2>&1 & recorder=$!
      sleep 7
      kill -INT $recorder; wait $recorder || true
      say "Video $style"
    done
  fi
  if [ "$name" = AppleTV ]; then
    # Startbildschirm mit dem App-Symbol
    limit 30 xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1 || true
    sleep 5
    limit 30 xcrun simctl io "$udid" screenshot "screenshots/$name-startbildschirm.png" >/dev/null 2>&1 || true
  fi
  if [ "$name" = AppleTV ]; then
    # Mit der Fernbedienung durch die App. Ein Fehler hier soll die Bilder nicht aufhalten.
    say "Fernbedienung"
    only=()
    for test in ${PRUEFUNGEN:-}; do only+=("-only-testing:Bedienung-tvOS/RemoteTests/$test"); done
    limit 900 xcodebuild test -project PluuuPlayer.xcodeproj -scheme Bedienung-tvOS -configuration Debug -destination "id=$udid" -derivedDataPath build-simulator \
      -resultBundlePath bedienung.xcresult -skipMacroValidation -skipPackagePluginValidation ONLY_ACTIVE_ARCH=NO ARCHS=arm64 TRAKT_CLIENT_ID=1 ANILIST_CLIENT_ID=1 CODE_SIGN_IDENTITY=- ${only[@]+"${only[@]}"} > bedienung.log 2>&1 || remoteFailed=1
    grep -E "Test Case .*(passed|failed)|error:" bedienung.log | sort -u | cut -c1-900 || tail -30 bedienung.log
    xcrun xcresulttool export attachments --path bedienung.xcresult --output-path screenshots/bedienung > /dev/null 2>&1 || true
    cp bedienung.log screenshots/ || true
  fi
  if [ -n "${FILM:-}" ] && [ "$name" != iPad ] && { wait "$film" 2>/dev/null || true; [ -s film/film.mkv ]; }; then
    say "Film"
    python3 -I Windows/Scripts/demo_server.py --videos film > film-server.log 2>&1 & server=$!
    sleep 2
    limit 30 xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1 || true
    limit 230 xcrun simctl launch --console-pty "$udid" "$bundle" -probe http://127.0.0.1:8097 > "screenshots/$name-film.log" 2>&1 & probe=$!
    for moment in 12 19 34 57 80 140; do
      sleep $((moment - ${passed:-0})); passed=$moment
      limit 20 xcrun simctl io "$udid" screenshot "screenshots/$name-film-$moment.png" >/dev/null 2>&1 || true
    done
    passed=0
    wait $probe || true
    kill $server || true
    grep -E "^(OK|FEHLER|STELLE|PROBE|Kein|Der Beispiel)" "screenshots/$name-film.log" || tail -30 "screenshots/$name-film.log"
  fi
  limit 60 xcrun simctl shutdown "$udid" || true
done
if [ -d motion ]; then
  wait
  inputs=() filter="" layout="" i=0
  for style in "${styles[@]}"; do
    [ -s "motion/$style.mov" ] || continue
    inputs+=(-i "motion/$style.mov")
    filter+="[$i:v]fps=24,scale=270:586,setpts=PTS-STARTPTS[v$i];"
    layout+="$((i % 6 * 270))_$((i / 6 * 586))|"
    i=$((i + 1))
  done
  streams=$(for n in $(seq 0 $((i - 1))); do printf "[v%s]" "$n"; done)
  ffmpeg -y -loglevel error "${inputs[@]}" -filter_complex "$filter${streams}xstack=inputs=$i:layout=${layout%|}[out]" \
    -map "[out]" -t 5 -c:v libx264 -crf 25 -pix_fmt yuv420p screenshots/bewegung.mp4 && say "Video mit $i Stilen" || say "Kein Video"
fi
# Full HD reicht zum Ansehen und lädt viel schneller.
sips --resampleHeightWidthMax 1920 screenshots/*.png >/dev/null
sips --resampleHeightWidthMax 1920 screenshots/bedienung/*.png >/dev/null 2>&1 || true
cp film.log film-server.log screenshots/ 2>/dev/null || true
cp ~/Library/Logs/DiagnosticReports/PluuuPlayer*.ips screenshots/ 2>/dev/null || true
ls screenshots
[ -z "${remoteFailed:-}" ] || { say "Die Bedienung mit der Fernbedienung ist nicht in Ordnung, siehe oben."; exit 1; }
