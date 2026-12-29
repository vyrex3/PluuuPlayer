# Prüft Live-TV, Qualität, DTS, Weiterschauen und Liederkennung in der echten App. Sender, Dienste und Umwandlung spielt der Beispielserver nach.
# Läuft bei GitHub (windows.yml).
param([Parameter(Mandatory)][string]$Output, [Parameter(Mandatory)][string]$Videos)
$ErrorActionPreference = 'Stop'
$windows = Resolve-Path "$PSScriptRoot\..\.."
$data = Join-Path $env:TEMP "pluuu-live-$PID"
New-Item -ItemType Directory -Force $Output, $data | Out-Null
$failures = @()

function Use-App { & "$PSScriptRoot\bedienen.ps1" @args }
function Test-That([string]$what, [bool]$isTrue) { if ($isTrue) { "OK      $what" } else { "FEHLER  $what"; $script:failures += $what } }
function Get-Names { @(Use-App list | ForEach-Object { ($_ -split ' \| ', 2)[1] }) }
function Test-Shown([string]$what, [string[]]$wanted) { $names = Get-Names; $missing = @($wanted | Where-Object { $names -notcontains $_ }); Test-That "$what$(if ($missing) { ", es fehlt: $($missing -join ', ')" })" (-not $missing) }
function Get-Server([string]$path) { Invoke-RestMethod "http://127.0.0.1:8097/$path" }
function Get-Open { @(Get-Server 'sender-offen' | ForEach-Object { $_ }) }
function Get-Reports { @(Get-Server 'berichte' | ForEach-Object { $_ }) }
function Get-Wanted { @(Get-Server 'anfragen' | ForEach-Object { $_ }) }
# Wartet, bis etwas eintritt, höchstens so viele Sekunden.
function Wait-Until([scriptblock]$check, [int]$seconds) { for ($i = 0; $i -lt $seconds * 2; $i++) { if (& $check) { return $true }; Start-Sleep -Milliseconds 500 }; $false }
function Test-Part([string]$name, [scriptblock]$steps) {
    "`n== $name"
    try { & $steps } catch {
        $script:failures += "${name}: $_"; "FEHLER  $_"
        try { Use-App "shot:$Output\Fehler $name.png" list } catch { "$_" }
        # Ein offener Player soll die nächste Prüfung nicht stören.
        try { Use-App 'click:Schließen' 'wait:1500' } catch { "Kein offener Player" }
    }
}

$server = Start-Process python -ArgumentList '-I', "`"$windows\Scripts\demo_server.py`"", '--sender', '450', '--videos', "`"$Videos`"" -WindowStyle Hidden -PassThru
$env:PLUUU_DATEN = $data
$env:PLUUU_TRACKER = 'http://127.0.0.1:8097/tracker'
# Der Rechner bei GitHub hat keinen Tonausgang. Dieser hier schluckt alles, auch Dolby Digital.
$env:PLUUU_TON = 'null'
$player = Start-Process "$windows\App\bin\Release\net10.0-windows\win-x64\PluuuPlayer.exe" -PassThru
try {
    for ($i = 0; $i -lt 60 -and -not (Get-Process -Id $player.Id).MainWindowTitle; $i++) { Start-Sleep -Milliseconds 500 }
    Use-App 'wait:1500' 'set:Adresse, z. B. 192.168.1.5:8096=127.0.0.1:8097' 'click:Verbinden' 'wait:1500' 'set:Benutzername=demo' 'set:Passwort=test' 'click:Anmelden' 'wait:2500'

    Test-Part 'Übersicht' {
        Use-App 'click:Live-TV' 'wait:2500' "shot:$Output\l1 Jetzt.png"
        Test-Shown 'Sender mit laufender Sendung' 'Nordfunk 1 einschalten', '1 · Nordfunk 1', 'Programm von Kanal Blau'
        Test-That 'Zu den Sendern steht da, was danach kommt' (@((Get-Names) -match '^\d\d:\d\d  \S').Count -ge 4)
        Use-App 'click:Programm' 'wait:2000' "shot:$Output\l2 Programm.png"
        $names = Get-Names
        Test-That 'Die Programmübersicht zeigt Sendungen mit Uhrzeit' (@($names -match '^Nordfunk 1, \d\d:\d\d: ').Count -ge 2)
        Use-App 'click:20:15' 'wait:2000' "shot:$Output\l3 Abend.png" 'click:Später' 'wait:1500' 'click:Jetzt läuft' 'wait:1200'
        Use-App 'set:Sender suchen=zzz' 'wait:1500'
        Test-Shown 'Eine Suche ohne Treffer sagt das auch' 'Nichts gefunden'
        Use-App 'set:Sender suchen=nachtm' 'wait:1500'
        Test-Shown 'Ein Sender ohne Programm bleibt in der Liste' 'Nachtmusik: Keine Angaben'
        Use-App 'set:Sender suchen=Sender 550' 'wait:1500' "shot:$Output\l4 Suche.png"
        Test-That 'Auch der letzte von 457 Sendern lässt sich finden' ((Get-Names) -contains 'Programm von Sender 550')
        Use-App 'set:Sender suchen=' 'click:Lieblingssender' 'wait:900'
        $names = Get-Names
        Test-That 'Lieblingssender filtern' ($names -contains 'Programm von Nordfunk 1' -and $names -notcontains 'Programm von Kanal Blau')
        Use-App 'click:Lieblingssender' 'wait:600' 'click:Jetzt' 'wait:900'
    }

    Test-Part 'Sender' {
        Use-App 'click:Nordfunk 1 einschalten'
        Test-That 'Der Sender läuft' (Wait-Until { (Get-Reports | Where-Object { $_.ItemId -eq 'c0' -and $_.Pfad -eq 'Sessions/Playing' }) } 25)
        Use-App 'wait:4000' 'key:M' 'wait:500' "shot:$Output\l5 Player.png"
        Test-Shown 'Der Player zeigt den Sender' 'LIVE'
        Test-That 'Im Player steht, was danach kommt' (@((Get-Names) -match '^Danach um ').Count -ge 1)
        Use-App 'click:Schließen'
        Test-That 'Nach dem Schließen ist der Anschluss frei' (Wait-Until { (Get-Open).Count -eq 0 } 6)

        # Wegschalten, bevor ein Bild da ist. Früher blieb der Sender dann belegt, und kein anderer ließ sich mehr öffnen.
        Use-App 'wait:800' 'click:Kinderwelle einschalten' 'wait:1500'
        Test-That 'Der stumme Sender ist geöffnet' (Wait-Until { (Get-Open) -contains 'c4' } 5)
        Use-App 'click:Schließen'
        Test-That 'Auch ein Sender ohne Bild wird wieder frei' (Wait-Until { (Get-Open).Count -eq 0 } 6)
        Use-App 'wait:800' 'click:Kanal Blau einschalten'
        Test-That 'Der nächste Sender startet' (Wait-Until { (Get-Reports | Where-Object { $_.ItemId -eq 'c1' -and $_.Pfad -eq 'Sessions/Playing' }) } 25)
        Use-App 'click:Schließen' 'wait:1500'
    }

    Test-Part 'Notwege' {
        Use-App 'click:Kinderwelle einschalten'
        Test-That 'Schweigt ein Sender, wandelt der Server ihn um' (Wait-Until { (Get-Reports | Where-Object { $_.ItemId -eq 'c4' -and $_.PlayMethod -eq 'Transcode' }) } 45)
        Test-That 'Bestellt ist das verträgliche Format' ((Get-Wanted)[-1].Umwandeln -eq 'ts')
        Test-That 'Dabei ist immer nur ein Anschluss belegt' ((Get-Open).Count -eq 1)
        Use-App "shot:$Output\l6 Umgewandelt.png" 'click:Schließen' 'wait:1500' 'click:Sport Direkt einschalten' 'wait:6000' "shot:$Output\l7 Kein Sender.png"
        Test-That 'Geht ein Sender gar nicht, steht der Grund da' (@((Get-Names) -match 'konnte den Sender nicht öffnen').Count -ge 1)
        Use-App 'click:Schließen' 'wait:1500'
        Test-That 'Danach ist nichts belegt' ((Get-Open).Count -eq 0)
    }

    Test-Part 'Qualität' {
        Use-App 'click:Einstellungen' 'wait:1500' 'pick:Qualität beim Schauen=720p · 5 Mbit/s' 'pick:Puffer=Groß' 'wait:600' "shot:$Output\q1 Einstellungen.png" 'click:Filme' 'wait:2000' 'click:Das Uhrwerk, 2021' 'wait:1500' "shot:$Output\q2 Film.png"
        Test-Shown 'Die Qualität steht neben „Abspielen“' 'Qualität beim Schauen'
        Use-App 'click:Abspielen'
        Test-That 'Der Server wandelt den Film um' (Wait-Until { (Get-Reports | Where-Object { $_.ItemId -eq 'm7' -and $_.PlayMethod -eq 'Transcode' }) } 25)
        $wanted = Get-Wanted | Where-Object { $_.Id -eq 'm7' } | Select-Object -Last 1
        Test-That "Bestellt sind 5 Mbit/s ($($wanted.Bitrate))" ($wanted.Bitrate -eq 5000000 -and -not $wanted.Direkt)
        Use-App 'wait:2500' 'key:M' 'wait:400' 'click:Sprache, Untertitel und Bild' 'wait:1200' "shot:$Output\q3 Menü.png" 'click:Original (Direct Play)'
        Test-That 'Im Player geht es zurück zum Original' (Wait-Until { (Get-Reports | Where-Object { $_.ItemId -eq 'm7' -and $_.Pfad -eq 'Sessions/Playing' })[-1].PlayMethod -eq 'DirectPlay' } 20)
        Use-App 'wait:1500' 'click:Fertig'
        if ($env:GITHUB_JOB -eq 'live') {
            # Mehr als zehn Minuten ohne Spulen. Nur die Meldungen des laufenden Originals zählen.
            $clock = [Diagnostics.Stopwatch]::StartNew()
            $start = (Get-Reports | Where-Object { $_.ItemId -eq 'm7' -and $_.Pfad -eq 'Sessions/Playing' } | Select-Object -Last 1)
            $first = [double]$start.PositionTicks / 1e7
            $last = $first
            "Dauertest gestartet bei $first s"
            for ($n = 1; $n -le 27; $n++) {
                Start-Sleep -Seconds 30
                $player.Refresh()
                if ($player.HasExited) { throw 'Player während des Dauertests beendet' }
                $reports = @(Get-Reports | Where-Object { $_.ItemId -eq 'm7' -and $_.PlayMethod -eq 'DirectPlay' -and $_.Pfad -like '*/Progress' -and $_.Zeit -ge $start.Zeit })
                $at = [math]::Round([double]$reports[-1].PositionTicks / 1e7, 2)
                $elapsed = [int]$clock.Elapsed.TotalSeconds
                $memory = [int]($player.WorkingSet64 / 1MB)
                Test-That "Dauertest $n/27 nach $elapsed s, Stelle $at s, $memory MiB, $($reports.Count) Meldungen" ($player.Responding -and $at -gt $last)
                $last = $at
                if ($n -in 1, 10, 21, 27) { Use-App "shot:$Output\Dauer-$n.png" }
                if ($n -in 5, 15) {
                    Use-App 'key:M'
                    $muted = -not $reports[-1].IsMuted
                    Test-That "Stumm umschalten bei Messung $n" (Wait-Until { $state = Get-Reports | Where-Object { $_.ItemId -eq 'm7' -and $_.Pfad -like '*/Progress' } | Select-Object -Last 1; $null -ne $state -and $state.IsMuted -eq $muted } 8)
                }
            }
            Test-That 'Der Film lief mindestens zehn Minuten weiter' ($last - $first -ge 600)
            Test-That 'Kein Neustart der Wiedergabe im Dauertest' (@(Get-Reports | Where-Object { $_.ItemId -eq 'm7' -and $_.Pfad -eq 'Sessions/Playing' -and $_.Zeit -gt $start.Zeit }).Count -eq 0)
            Use-App 'key:M' 'wait:500'
        }
        Use-App 'click:Schließen' 'wait:1500'
    }

    Test-Part 'DTS' {
        Use-App 'click:Einstellungen' 'wait:1500' 'pick:DTS umwandeln in=Dolby Digital 5.1' 'wait:600' 'click:Filme' 'wait:1500' 'click:Föhnsturm, 2024' 'wait:1500' 'click:Abspielen'
        Test-That 'Der Film mit DTS läuft' (Wait-Until { (Get-Reports | Where-Object { $_.ItemId -eq 'm8' -and $_.Pfad -eq 'Sessions/Playing' }) } 20)
        Use-App 'wait:8000' 'key:M' 'wait:400' "shot:$Output\d1 DTS.png"
        Test-Shown 'DTS kommt als Dolby Digital heraus' 'DTS → Dolby Digital 5.1'
        Test-That 'Der Film läuft dabei weiter' (Wait-Until { (Get-Reports | Where-Object { $_.ItemId -eq 'm8' -and $_.Pfad -like '*Progress' -and $_.PositionTicks -gt 50000000 }) } 15)
        Use-App 'click:Schließen' 'wait:1500'
    }

    Test-Part 'Weiterschauen' {
        Use-App 'click:Einstellungen' 'wait:1200' 'click:Tracker' 'wait:1000' 'click:Trakt' 'wait:900' 'click:Bei Trakt anmelden' 'wait:4500' 'click:Weiterschauen, wo Trakt aufgehört hat' 'wait:1500' "shot:$Output\w1 Tracker.png" 'click:Start' 'wait:3500' "shot:$Output\w2 Start.png"
        Test-Shown 'Die Reihe des Dienstes steht auf der Startseite' 'Weiterschauen mit Trakt', 'Hafenviertel, S1 E3 · Lotsen'
        Use-App 'click:Filme' 'wait:1200' 'click:Neonregen, 2026' 'wait:1800' "shot:$Output\w3 Film.png"
        Test-Shown 'Der Film geht an der Stelle von Trakt weiter' 'Weiter ab 0:25'
        Use-App 'click:Weiter ab 0:25'
        Test-That 'Der Player beginnt dort' (Wait-Until { $first = Get-Reports | Where-Object { $_.ItemId -eq 'm4' } | Select-Object -First 1; $first -and $first.PositionTicks -ge 240000000 } 20)
    }

    Test-Part 'Lied' {
        Use-App 'wait:5000' 'key:L' 'wait:4000' 'key:M' 'wait:500' "shot:$Output\m1 Lied.png"
        # Der Name steht als reiner Text da, die Liste nennt ihn trotzdem.
        Test-Shown 'Das Lied wird angezeigt' 'Salz auf der Haut', 'Die Leuchttürme', 'Anhören'
        Use-App 'click:Lied schließen' 'wait:600'
        Test-That 'Die Anzeige lässt sich schließen' ((Get-Names) -notcontains 'Salz auf der Haut')
        Use-App 'click:Schließen' 'wait:1500'
    }
}
catch { $failures += "$_"; "FEHLER  $_" }
finally {
    $player, $server | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    if (Test-Path "$data\vorlesen.log") { Copy-Item "$data\vorlesen.log" "$Output\vorlesen.log" }
    if (Test-Path "$data\fehler.log") { Copy-Item "$data\fehler.log" "$Output\fehler-live.log"; $failures += 'Die App hat einen Fehler gemeldet'; Get-Content "$data\fehler.log" -Encoding UTF8 }
}
if ($failures) { "`n$($failures.Count) Fehler"; exit 1 }
"`nAlles in Ordnung"
