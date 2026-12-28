#!/bin/bash
# Baut den FFmpeg-Tondecoder für Media3 und legt ihn als AAR in Android/app/libs ab. Läuft nur unter Linux, also in der Cloud.
#
# Warum selbst gebaut: Google bietet ihn nicht fertig an, und die verbreiteten Pakete stehen unter GPL. Hier ist FFmpeg ohne
# --enable-gpl eingestellt und bleibt damit LGPL. Es sind nur Tondecoder dabei, Bilder rechnet immer das Gerät.
set -euo pipefail

MEDIA3=1.11.2   # wie in gradle/libs.versions.toml
FFMPEG=n6.0.1   # Reihe 6.0, von Media3 empfohlen
DECODERS=(ac3 eac3 dca truehd mlp mp3 aac flac alac vorbis opus amrnb amrwb pcm_mulaw pcm_alaw)

target="$(cd "$(dirname "$0")/.." && pwd)/app/libs"
ndk="${ANDROID_NDK_LATEST_HOME:-$ANDROID_NDK_HOME}"
work="$(mktemp -d)"
git -c advice.detachedHead=false clone -q --depth 1 --branch "$MEDIA3" https://github.com/androidx/media "$work/media"
module="$work/media/libraries/decoder_ffmpeg/src/main"
git -c advice.detachedHead=false clone -q --depth 1 --branch "$FFMPEG" https://github.com/FFmpeg/FFmpeg "$module/jni/ffmpeg"

cd "$module/jni"
bash build_ffmpeg.sh "$module" "$ndk" linux-x86_64 23 "${DECODERS[@]}" > "$work/ffmpeg.log" 2>&1 || { tail -60 "$work/ffmpeg.log"; exit 1; }
# Zur Sicherheit: GPL oder „nonfree" darf nie hineingeraten.
grep -q '#define CONFIG_GPL 0' ffmpeg/config.h && grep -q '#define CONFIG_NONFREE 0' ffmpeg/config.h
grep -q 'LGPL version 2.1 or later' ffmpeg/config.h

cd "$work/media"
./gradlew :lib-decoder-ffmpeg:assembleRelease --console=plain -q
mkdir -p "$target"
cp "$(find libraries/decoder_ffmpeg -name '*release*.aar' | head -1)" "$target/media3-ffmpeg.aar"
unzip -l "$target/media3-ffmpeg.aar" | grep '\.so'
