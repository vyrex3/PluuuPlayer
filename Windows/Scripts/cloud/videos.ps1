# Erzeugt die Testfilme für live-test.ps1. Läuft bei GitHub (windows.yml).
param([Parameter(Mandatory)][string]$Folder)
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
$work = Join-Path $env:TEMP "ffmpeg-$PID"
New-Item -ItemType Directory -Force $Folder, $work | Out-Null
Invoke-WebRequest https://github.com/BtbN/FFmpeg-Builds/releases/download/latest/ffmpeg-master-latest-win64-lgpl.zip -OutFile "$work\ffmpeg.zip" -UseBasicParsing
Expand-Archive "$work\ffmpeg.zip" "$work\ffmpeg"
$ffmpeg = (Get-ChildItem "$work\ffmpeg" -Recurse -Filter ffmpeg.exe).FullName
$picture = '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=25'
$sound = '-f', 'lavfi', '-i', 'sine=frequency=220:sample_rate=48000'
function New-Film([string]$name, [string[]]$options) {
    & $ffmpeg -loglevel error @picture @sound -t 120 @options "$Folder\$name"
    if ($LASTEXITCODE) { throw "Testfilm $name fehlt" }
}
# Kapitel stehen hier nur in der Datei, nicht auf dem Server.
$chapters = ";FFMETADATA1`n" + ((@(@(0, 'Prolog'), @(30, 'Chapter 02'), @(75, 'Abspann')) | ForEach-Object { "[CHAPTER]`nTIMEBASE=1/1`nSTART=$($_[0])`nEND=$($_[0] + 30)`ntitle=$($_[1])`n" }) -join '')
[IO.File]::WriteAllText("$work\kapitel.txt", $chapters)
& $ffmpeg -loglevel error @picture @sound -i "$work\kapitel.txt" -map_metadata 2 -map 0:v -map 1:a -t 120 -c:v mpeg4 -q:v 6 -c:a aac "$Folder\film.mkv"
if ($LASTEXITCODE) { throw 'Testfilm film.mkv fehlt' }
New-Film 'dts.mkv' ('-c:v mpeg4 -q:v 6 -af aformat=channel_layouts=5.1(side) -c:a dca -strict -2 -b:a 768k' -split ' ')
New-Film 'sender.ts' ('-c:v mpeg2video -b:v 1500k -g 25 -c:a mp2 -f mpegts' -split ' ')
New-Film 'klein.m3u8' (('-c:v libopenh264 -b:v 500k -g 50 -c:a aac -f hls -hls_time 4 -hls_playlist_type vod -hls_segment_filename' -split ' ') + "$Folder\klein%d.ts")
Get-ChildItem $Folder | Where-Object { $_.Name -notlike 'klein*.ts' } | ForEach-Object { '{0,-12} {1,6} KB' -f $_.Name, [int]($_.Length / 1KB) }
