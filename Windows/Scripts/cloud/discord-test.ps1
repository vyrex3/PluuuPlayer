# Prüft die Discord-Anzeige in der echten App, mit Beispielserver und nachgebautem Discord. Läuft bei GitHub (windows.yml),
# damit auf dem eigenen PC kein zweites Fenster aufgeht. Vorher bauen: App mit -p:DiscordClientId=42, discord_server.cs nach -Discord.
param([Parameter(Mandatory)][string]$Output, [Parameter(Mandatory)][string]$Discord, [Parameter(Mandatory)][string]$Videos)
$ErrorActionPreference = 'Stop'
$windows = Resolve-Path "$PSScriptRoot\..\.."
$app = "$windows\App\bin\Release\net10.0-windows\win-x64\PluuuPlayer.exe"
$log = "$Output\discord.log"
$data = Join-Path $env:TEMP "pluuu-daten-$PID"
New-Item -ItemType Directory -Force $Output, $data | Out-Null
$failures = @()
$script:seen = 0

function Use-App { & "$PSScriptRoot\bedienen.ps1" @args }
function Get-Log { if (Test-Path $log) { @(Get-Content $log -Encoding UTF8) } else { @() } }
# Wartet auf eine neue Zeile in der Mitschrift, auf die alle Muster passen.
function Test-Shown([string]$what, [string[]]$patterns, [int]$seconds = 15) {
    $end = (Get-Date).AddSeconds($seconds)
    do {
        $lines = Get-Log
        for ($i = $script:seen; $i -lt $lines.Count; $i++) {
            if (-not ($patterns | Where-Object { $lines[$i] -notmatch $_ })) { $script:seen = $i + 1; "OK      $what"; return }
        }
        Start-Sleep -Milliseconds 200
    } while ((Get-Date) -lt $end)
    "FEHLER  $what"; $lines | Select-Object -Skip $script:seen | ForEach-Object { "          $_" }
    $script:failures += $what
}
function Start-Discord { Start-Process $Discord -ArgumentList "`"$log`"" -WindowStyle Hidden -PassThru }

$server = Start-Process python -ArgumentList '-I', "`"$windows\Scripts\demo_server.py`"", '--videos', "`"$Videos`"" -WindowStyle Hidden -PassThru
$fake = Start-Discord
$env:PLUUU_DATEN = $data
$env:PLUUU_PROTOKOLL = '1'
# Ohne Nachfrage nach der Quelle startet der Film sofort.
[IO.File]::WriteAllText("$data\wiedergabe.json", '{"SourceChoice":"Never"}')
$player = Start-Process $app -PassThru -RedirectStandardOutput "$Output\app.log"
try {
    for ($i = 0; $i -lt 60 -and -not (Get-Process -Id $player.Id).MainWindowTitle; $i++) { Start-Sleep -Milliseconds 500 }
    Use-App 'set:Adresse, z. B. 192.168.1.5:8096=127.0.0.1:8097' 'click:Verbinden' 'wait:1500' 'set:Benutzername=demo' 'set:Passwort=test' 'click:Anmelden' 'wait:2500'
    Use-App 'click:Einstellungen' 'wait:1000' "shot:$Output\1 Einstellungen.png" 'click:Discord' 'wait:800' "shot:$Output\2 Discord aus.png"
    if ((Get-Log) -match 'verbunden') { $failures += 'Ausgeschaltet darf nichts verbunden sein' }
    Use-App 'pick:In Discord zeigen=Titel und Poster'
    Test-Shown 'Verbindet sich nach dem Einschalten' 'verbunden'
    Use-App 'wait:500' "shot:$Output\3 Discord an.png"

    Use-App 'click:Filme' 'wait:1500' 'click:Nordlicht, 2025' 'wait:1500' 'click:Von vorn'
    Test-Shown 'Film mit Zeitleiste und Poster' '"details":"Nordlicht"', '"state":"2025"', '"start":\d{13},"end":\d{13}', 'image\.tmdb\.org' 40
    Use-App 'key:Space'
    Test-Shown 'Pause ohne Zeitleiste' '"state":"Pausiert · 2025"', '^((?!timestamps).)*$'
    Use-App 'key:Space'
    Test-Shown 'Weiter mit Zeitleiste' '"state":"2025"', 'timestamps'
    Use-App 'key:D5'
    Test-Shown 'Neue Zeit nach dem Spulen' '"state":"2025"', 'timestamps'
    Use-App 'key:Escape'
    Test-Shown 'Nach dem Schließen leer' 'zeigt nichts'

    # Die gemerkte Stelle steht schon in der ersten Meldung an den Server. So bleibt sie erhalten, auch wenn man den Film gleich wieder schließt.
    Use-App 'wait:800' 'click:Weiter ab 42:00' 'wait:6000'
    # Der Testfilm ist kürzer als die Stelle und schließt sich meist selbst. Escape führte dann von der Filmseite weg.
    if (-not (@(Use-App list) -like '*| Von vorn')) { Use-App 'key:Escape' 'wait:1500' }
    $start = (Invoke-RestMethod http://127.0.0.1:8097/berichte) | ForEach-Object { $_ } | Where-Object { $_.Pfad -eq 'Sessions/Playing' } | Select-Object -Last 1
    if ($start.PositionTicks -eq 25200000000) { 'OK      Die gemerkte Stelle bleibt erhalten' } else { $failures += 'Stelle'; "FEHLER  Gemeldet wurde $($start.PositionTicks)" }
    $script:seen = (Get-Log).Count

    Use-App 'wait:800' 'click:Live-TV' 'wait:1500' 'click:Kanal Blau einschalten'
    Test-Shown 'Sender mit Sendung' '"details":"Kanal Blau"', '"state":"\w' 40
    Use-App 'key:Escape'
    Test-Shown 'Sender aus' 'zeigt nichts'

    Use-App 'wait:800' 'click:Serien' 'wait:1500' 'click:Hafenviertel, 2024' 'wait:1500' 'click:2. Strandgut abspielen'
    Test-Shown 'Folge läuft und ist nicht pausiert' '"details":"Hafenviertel"', '"state":"S1 E2 · Strandgut"', 'timestamps' 40
    Use-App 'key:N'
    Test-Shown 'Nächste Folge' '"state":"S1 E3 · Lotsen"', 'timestamps' 40
    Stop-Process -Id $fake.Id -Force
    Start-Sleep -Seconds 1
    $fake = Start-Discord
    Test-Shown 'Nach einem Neustart von Discord wieder da' '"state":"S1 E3 · Lotsen"' 30
    Use-App 'key:Escape'
    Test-Shown 'Folge aus' 'zeigt nichts'

    # Jeder Bereich öffnet sich dort, wo er zuletzt stand: die Einstellungen bei „Discord", die Filme bei „Nordlicht".
    Use-App 'wait:800' 'click:Einstellungen' 'wait:800' 'pick:In Discord zeigen=Nur Pluuu Player' 'click:Filme' 'wait:1500' 'click:Von vorn'
    Test-Shown 'Nur Pluuu Player verrät keinen Titel' '"status_display_type":0', '^((?!Nordlicht|details|assets|"end").)*$' 40
    Use-App 'key:Escape' 'wait:800'
    Test-Shown 'Film aus' 'zeigt nichts'
    Use-App 'click:Einstellungen' 'wait:800' 'pick:In Discord zeigen=Aus'
    Test-Shown 'Ausschalten trennt die Verbindung' 'getrennt'

    # Nur bis zum Anmeldecode. Bestätigen kann ihn allein ein Mensch mit Konto beim Dienst.
    Use-App 'click:Zurück' 'wait:600' 'click:Tracker' 'wait:800' "shot:$Output\4 Tracker.png"
    foreach ($service in 'Trakt', 'Simkl', 'WeTrakr') {
        Use-App "click:$service" 'wait:600' "click:Bei $service anmelden" 'wait:4500'
        Set-Clipboard 'etwas anderes'
        Use-App 'click:Code kopieren' 'wait:500' "shot:$Output\5 $service.png"
        $code = Get-Clipboard
        if ((Use-App list) -contains "Text | $code") { "OK      $service`: Code lässt sich kopieren" } else { $failures += $service; "FEHLER  $service`: kopiert wurde '$code'"; Use-App list }
        Use-App 'click:Abbrechen' 'wait:600' 'click:Zurück' 'wait:600'
    }
}
catch {
    $failures += "$_"
    "FEHLER  $_"
    try { Use-App "shot:$Output\Fehler.png" list } catch { "$_" }
}
finally {
    $player, $fake, $server | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    if (Test-Path "$data\fehler.log") { Copy-Item "$data\fehler.log" $Output; $failures += 'Die App hat einen Fehler gemeldet, siehe fehler.log'; Get-Content "$data\fehler.log" -Encoding UTF8 }
}
if ($failures) { "`n$($failures.Count) Fehler"; exit 1 }
"`nAlles in Ordnung"
