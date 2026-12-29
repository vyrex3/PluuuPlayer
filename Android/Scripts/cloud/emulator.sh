#!/bin/bash
# Startet auf dem Cloud-Rechner einen Emulator, dazu Testfilme und den Beispielserver, und führt eine Prüfung aus.
# Aufruf: bash Android/Scripts/cloud/emulator.sh <Systemabbild> <Gerät> <Prüfung.py> <APK> <Ausgabe> [Teil]
set -euo pipefail
image=$1 profile=$2 test=$3 apk=$4 output=$5
here="$(cd "$(dirname "$0")" && pwd)"
export ANDROID_AVD_HOME="$RUNNER_TEMP/avd" PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
mkdir -p "$output" "$ANDROID_AVD_HOME" "$RUNNER_TEMP/videos"

echo 'KERNEL=="kvm", GROUP="kvm", MODE="0666", OPTIONS+="static_node=kvm"' | sudo tee /etc/udev/rules.d/99-kvm.rules > /dev/null
sudo udevadm control --reload-rules && sudo udevadm trigger --name-match=kvm

# „Zusammen“ prüft gegen einen echten Jellyfin-Server statt gegen den Beispielserver.
isReal=; [[ "${6:-}" == Zusammen* ]] && isReal=1

# Je ein Dauertest auf dem Handy und den drei Fernsehern. Die übrigen Prüfungen behalten ihre kurzen Filme.
# Vergleich mit durchgängiger AC-3-Spur. Gleiche Messdauer auf allen Geräten.
if [[ "$test" == fernseher*-test.py || "${6:-}" == Player ]]; then export PLUUU_PROBEN=22; fi
if [[ -n "${PLUUU_PROBEN:-}" ]]; then export PLUUU_DAUER=$((PLUUU_PROBEN * 30 + 100)); fi

films() {
  { sudo apt-get update -qq && sudo apt-get install -y -qq --no-install-recommends ffmpeg; } > /dev/null
  if [ $isReal ]; then
    local films="$RUNNER_TEMP/videos" picture=(-y -loglevel error -f lavfi -i "testsrc2=size=1280x720:rate=24" -f lavfi -i "sine=frequency=220" -t 120 -preset ultrafast -pix_fmt yuv420p -g 48)
    ffmpeg "${picture[@]}" -c:v libx264 -c:a aac "$films/film.mkv" &
    ffmpeg "${picture[@]}" -c:v libx264 -b:v 1500k -maxrate 1500k -bufsize 3000k -c:a aac -f mpegts "$films/sender.ts" &
    wait
    return
  fi
  # Zwei echte Tonproben aus der Testsammlung von FFmpeg, denn selbst erzeugtes TrueHD entspricht nicht dem von Discs.
  local samples=https://fate-suite.ffmpeg.org films="$RUNNER_TEMP/videos"
  # Der Server dort bricht manchmal mitten im Laden ab.
  local load=(curl -sfL --retry 8 --retry-all-errors --retry-delay 4)
  "${load[@]}" -o "$RUNNER_TEMP/ton.dts" $samples/dts/master_audio_7.1_24bit.dts
  "${load[@]}" -o "$RUNNER_TEMP/ton.thd" $samples/truehd/atmos.thd
  # Drei Tonarten, die Android selbst nicht kann. So zeigt sich, ob der eigene Decoder arbeitet.
  local picture=(-y -loglevel error -f lavfi -i "testsrc2=size=1280x720:rate=24")
  local rest=(-map 0:v -map 1:a -t 90 -c:v libx264 -preset ultrafast -pix_fmt yuv420p -g 48)
  ffmpeg "${picture[@]}" -f lavfi -i "sine=frequency=220" "${rest[@]}" -c:a ac3 -ac 6 "$films/film.mkv" &
  ffmpeg "${picture[@]}" -stream_loop -1 -i "$RUNNER_TEMP/ton.dts" "${rest[@]}" -c:a copy "$films/klein.mkv" &
  # Ein Sender, der in Echtzeit läuft, und die umgewandelte Fassung in Stücken
  ffmpeg "${picture[@]}" -f lavfi -i "sine=frequency=330" "${rest[@]}" -t 120 -c:a aac -f mpegts "$films/sender.ts" &
  ffmpeg "${picture[@]}" -f lavfi -i "sine=frequency=440" "${rest[@]}" -s 640x360 -c:a aac -f hls -hls_time 4 -hls_playlist_type vod -hls_segment_filename "$films/klein%d.ts" "$films/klein.m3u8" &
  ffmpeg "${picture[@]}" -stream_loop -1 -i "$RUNNER_TEMP/ton.thd" "${rest[@]}" -c:a copy "$films/hdr.mkv" &
  wait
  if [[ -n "${PLUUU_DAUER:-}" ]]; then
    mv "$films/film.mkv" "$films/film-kurz.mkv"
    ffmpeg "${picture[@]}" -f lavfi -i "sine=frequency=220" "${rest[@]}" -t "$PLUUU_DAUER" -threads:v 2 -flags:v +bitexact -flags:a +bitexact -fflags +bitexact -c:a ac3 -ac 6 "$films/film.mkv"
    sha256sum "$films/film.mkv" | cut -d' ' -f1 | sed 's/^/Referenz AC3 /'
    if [[ "$test" == fernseher-alt-test.py ]]; then
      # Ton der bisherigen Testdatei vor dem Austausch separat prüfen.
      python3 "$here/tonprobe.py" "$films/hdr.mkv" "$films/film.mkv"
      for name in hdr klein; do
        mv "$films/$name.mkv" "$films/$name-kurz.mkv"
        ln "$films/film.mkv" "$films/$name.mkv"
      done
    fi
  fi
}
films & filming=$!
if [ $isReal ]; then
  mkdir -p "$RUNNER_TEMP/jellyfin/config" "$RUNNER_TEMP/jellyfin/cache" "$RUNNER_TEMP/medien"
  docker run -d --name jellyfin --network host --user "$(id -u):$(id -g)" -v "$RUNNER_TEMP/jellyfin/config:/config" -v "$RUNNER_TEMP/jellyfin/cache:/cache" \
    -v "$RUNNER_TEMP/medien:$RUNNER_TEMP/medien" jellyfin/jellyfin:latest > /dev/null & pulling=$!
fi
yes 2> /dev/null | sdkmanager --install emulator "$image" > /dev/null || true
echo no | avdmanager create avd -n pluuu -k "$image" -d "$profile" --force > /dev/null
{ echo hw.ramSize=3072; echo hw.keyboard=yes; echo disk.dataPartition.size=6G; } >> "$ANDROID_AVD_HOME/pluuu.avd/config.ini"
# Der Emulator übernimmt beim Start den Schlüssel von adb. Ohne ihn fragt er am Bildschirm nach einer Freigabe.
adb start-server
emulator -avd pluuu -no-window -gpu swiftshader_indirect -noaudio -no-boot-anim -no-snapshot -no-metrics > "$output/emulator.txt" 2>&1 &
timeout 300 adb wait-for-device shell 'until [ "$(getprop sys.boot_completed)" = 1 ]; do sleep 2; done'
timeout 60 adb shell 'settings put global hide_error_dialogs 1; settings put secure immersive_mode_confirmations confirmed; input keyevent 82' || true
wait $filming
ls -la "$RUNNER_TEMP/videos"
scripts="$here/../../../Windows/Scripts"
if [ $isReal ]; then
  wait $pulling
  python3 -u "$scripts/cloud/echter_server.py" --medien "$RUNNER_TEMP/medien" --videos "$RUNNER_TEMP/videos" > "$output/server.txt" 2>&1 &
  for _ in $(seq 240); do curl -s http://127.0.0.1:8099/bereit | grep -qE '"Bereit": true|"Fehler": "' && break; sleep 1; done
  curl -s http://127.0.0.1:8099/bereit
else
  python3 -u "$scripts/demo_server.py" --echter-anime --sender 450 --videos "$RUNNER_TEMP/videos" > "$output/server.txt" 2>&1 &
fi
echo "Emulator bereit nach $SECONDS s"
timeout 180 adb install -r "$apk"
# Nach dem Start räumt Android noch auf. Vorher lässt sich der Bildschirm nicht zuverlässig auslesen.
for _ in $(seq 30); do
  [ "$(timeout 20 adb shell "cut -d. -f1 /proc/loadavg" | tr -d '\r')" -lt 3 ] && break
  sleep 3
done
# Auf alten Fassungen stürzt manchmal ein Dienst von Google ab, und seine Meldung liegt dann über der App.
timeout 60 adb shell 'pm disable-user --user 0 com.google.android.configupdater; am force-stop com.google.android.configupdater; am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS' > /dev/null 2>&1 || true
echo "Prüfung beginnt nach $SECONDS s"
limit=1100
if [[ -n "${PLUUU_DAUER:-}" ]]; then limit=1740; fi
status=0; timeout "$limit" python3 -u "$here/$test" "$output" "${6:-}" || status=$?
[ $isReal ] && docker logs jellyfin > "$output/jellyfin.txt" 2>&1
timeout 20 adb emu kill > /dev/null 2>&1 || true
exit $status
