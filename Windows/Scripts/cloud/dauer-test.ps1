# Benutzt die App zehn Minuten lang ohne Pause: blättern, abspielen, spulen, Quelle, Folge, Sender und Stil wechseln, schnell auf und zu.
# Nach jeder Runde misst es Speicher, Fenstergriffe und Tempo. So zeigt sich, was erst mit der Zeit kaputtgeht. Läuft bei GitHub (dauer.yml).
param([Parameter(Mandatory)][string]$Output, [Parameter(Mandatory)][string]$Videos, [int]$Minutes = 10, [switch]$WithRoots)
$ErrorActionPreference = 'Stop'
$windows = Resolve-Path "$PSScriptRoot\..\.."
$data = Join-Path $env:TEMP "pluuu-dauer-$PID"
New-Item -ItemType Directory -Force $Output, $data | Out-Null
$failures = @(); $rounds = @()

function Use-App { & "$PSScriptRoot\bedienen.ps1" @args }
function Test-That([string]$what, [bool]$isTrue) { if ($isTrue) { "OK      $what" } else { "FEHLER  $what"; $script:failures += $what } }
function Get-Reports { Invoke-RestMethod http://127.0.0.1:8097/berichte }
function Get-Open { @(Invoke-RestMethod http://127.0.0.1:8097/sender-offen | ForEach-Object { $_ }) }
function Wait-Until([scriptblock]$check, [int]$limit) { for ($i = 0; $i -lt $limit * 5; $i++) { if (& $check) { return $true }; Start-Sleep -Milliseconds 200 }; $false }
function Wait-Playing([string]$id) { if (-not (Wait-Until { $last = @(Get-Reports)[-1]; $last -and $last.ItemId -eq $id -and $last.Pfad -notlike '*Stopped' } 25)) { throw "$id läuft nicht" } }
function Test-Part([string]$name, [scriptblock]$part) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    try { & $part } catch {
        $script:failures += "Runde $round, $name`: $_"; "FEHLER  Runde $round, $name`: $_"
        'Die letzten Tasten:'; Get-Content "$data\tasten.log" -Encoding UTF8 -ErrorAction SilentlyContinue | Select-Object -Last 8 | ForEach-Object { "    $_" }
        try { Use-App "shot:$Output\Fehler $round $name.png" list | Select-Object -First 60 } catch { "$_" }
        try { Use-App 'key:Escape' 'wait:600' 'key:Escape' 'wait:1200' } catch { "$_" }
    }
    if ($clock.Elapsed.TotalSeconds -gt 70) { "HINWEIS Runde $round, $name dauerte $([int]$clock.Elapsed.TotalSeconds) s" }
}

$server = Start-Process python -ArgumentList '-I', "`"$windows\Scripts\demo_server.py`"", '--sender', '450', '--reihen', '30', '--videos', "`"$Videos`"" -WindowStyle Hidden -PassThru
$env:PLUUU_DATEN = $data; $env:PLUUU_LECKS = '1'; $env:PLUUU_TON = 'null'; $env:PLUUU_TRACKER = 'http://127.0.0.1:8097/tracker'
$player = Start-Process "$windows\App\bin\Release\net10.0-windows\win-x64\PluuuPlayer.exe" -PassThru
$round = 0
$styles = 'Dark', 'Ultra Dark', 'Anime', 'Modern', 'Cartoon'
try {
    for ($i = 0; $i -lt 60 -and -not (Get-Process -Id $player.Id).MainWindowTitle; $i++) { Start-Sleep -Milliseconds 500 }
    Use-App 'wait:1500' 'set:Adresse, z. B. 192.168.1.5:8096=127.0.0.1:8097' 'click:Verbinden' 'wait:1500' 'set:Benutzername=demo' 'set:Passwort=test' 'click:Anmelden' 'wait:3000'
    $end = (Get-Date).AddMinutes($Minutes)
    while ((Get-Date) -lt $end) {
        $round++; $clock = [Diagnostics.Stopwatch]::StartNew()
        Test-Part 'Blättern' {
            Use-App 'click:Start' 'wait:500' 'scroll:40' 'wait:200' 'scroll:90' 'wait:200' 'scroll:0' 'click:Filme' 'wait:400' 'click:Serien' 'wait:300' 'click:Anime' 'wait:300' 'click:Live-TV' 'wait:600' 'click:Erkunden' 'wait:700' 'scroll:60' 'click:Suche' 'wait:300'
            Use-App 'set:Suche nach=nor' 'wait:700' 'set:Suche nach=nordl' 'wait:700' 'click:Filme' 'wait:300'
        }
        Test-Part 'Film' {
            Use-App 'click:Start' 'wait:200' 'click:Filme' 'wait:300' 'click:Filme' 'wait:500' 'click:Nordlicht, 2025' 'wait:900' 'click:Von vorn' 'wait:900' 'click:4K Fassung'
            Wait-Playing 'm1'
            Use-App 'wait:1500' 'key:C' 'wait:500' 'click:Das Signal' 'wait:400' 'key:PageDown' 'wait:300' 'key:PageDown' 'wait:300' 'key:PageUp' 'wait:300' 'click:Info' 'wait:400' 'click:Charaktere' 'wait:500' 'click:Quelle' 'wait:400' 'click:Full HD' 'wait:2500' 'click:4K kompakt' 'wait:2000' 'key:Escape' 'wait:300'
            Use-App 'key:Right' 'key:Right' 'key:Right' 'key:Left' 'key:Space' 'wait:200' 'key:Space' 'wait:800' 'key:Escape' 'wait:900'
        }
        Test-Part 'Serie' {
            Use-App 'click:Serien' 'wait:300' 'click:Serien' 'wait:500' 'click:Hafenviertel, 2024' 'wait:1200' 'click:1. Flut abspielen'
            Wait-Playing 'x1'
            Use-App 'wait:1000' 'key:E' 'wait:900' 'click:2. Strandgut'
            Wait-Playing 'x2'
            Use-App 'click:Staffel 2' 'wait:700' 'click:3. Heimathafen'
            Wait-Playing 'y3'
            Use-App 'key:Escape' 'wait:300' 'key:Escape' 'wait:900'
        }
        Test-Part 'Sender' {
            Use-App 'click:Live-TV' 'wait:900' 'click:Jetzt' 'wait:500' 'click:Nordfunk 1 einschalten'
            Wait-Playing 'c0'
            # Schnell durchschalten, ohne auf ein Bild zu warten.
            Use-App 'key:Down' 'wait:250' 'key:Down' 'wait:250' 'key:Up' 'wait:250' 'key:Up' 'wait:3000' 'key:Escape' 'wait:900'
            if (-not (Wait-Until { (Get-Open).Count -eq 0 } 8)) { throw "Nach dem Schließen ist noch belegt: $(Get-Open)" }
        }
        Test-Part 'Schnell auf und zu' {
            foreach ($wait in 100, 500, 1500) { Use-App 'click:Filme' 'wait:200' 'click:Filme' 'wait:300' 'click:Neonregen, 2026' 'wait:600' 'click:Abspielen' "wait:$wait" 'key:Escape' 'wait:700' }
        }
        Test-Part 'Stil' { Use-App 'click:Einstellungen' 'wait:300' 'click:Einstellungen' 'wait:700' 'click:Aussehen' 'wait:700' "click:$($styles[$round % $styles.Count])" 'wait:700' 'click:Start' 'wait:900' }
        # Beim Auslesen hält dieses Skript Ansichten der App fest, bis es selbst aufräumt. Sonst sähe das wie ein Leck der App aus.
        [GC]::Collect(); [GC]::WaitForPendingFinalizers(); [GC]::Collect()
        $process = Get-Process -Id $player.Id
        if (-not $process.Responding) { $failures += "Runde $round`: Das Fenster antwortet nicht." }
        # Fünf Sekunden Ruhe auf der Startseite: So viel braucht die App, wenn nichts passiert.
        Start-Sleep -Seconds 6; $before = (Get-Process -Id $player.Id).CPU; Start-Sleep -Seconds 5; $process = Get-Process -Id $player.Id
        $now = [pscustomobject]@{ Runde = $round; Sekunden = [int]$clock.Elapsed.TotalSeconds; MB = [int]($process.PrivateMemorySize64 / 1MB); Griffe = $process.HandleCount; Faeden = $process.Threads.Count; Last = [math]::Round(($process.CPU - $before) / 5 * 100) }
        $rounds += $now
        'Runde {0,2}: {1,3} s, {2,4} MB, {3,5} Griffe, {4,3} Fäden, in Ruhe {5,3} % eines Kerns' -f $now.Runde, $now.Sekunden, $now.MB, $now.Griffe, $now.Faeden, $now.Last
        "    $(Get-Content "$data\speicher.log" -Encoding UTF8 -ErrorAction SilentlyContinue | Select-Object -Last 1)"
    }
    Use-App "shot:$Output\Am Ende.png"
    if ($WithRoots) { & "$PSScriptRoot\halter.ps1" -Id $player.Id -Types DetailPage, PlayerView, DesignPage }
    # Die erste Runde lädt alles zum ersten Mal, verglichen wird deshalb ab der zweiten.
    if ($rounds.Count -ge 4) {
        $first, $last = $rounds[1], $rounds[-1]
        # Was dieses Skript ausliest, hält Windows für Vorleseprogramme fest. Der Speicher wächst hier deshalb immer. Ob die App selbst etwas liegen lässt, prüft leck-test.ps1.
        "HINWEIS Speicher beim Auslesen: $($first.MB) → $($last.MB) MB"
        Test-That "Es bleiben keine Griffe liegen ($($first.Griffe) → $($last.Griffe))" ($last.Griffe -lt $first.Griffe * 1.25 + 100)
        Test-That "Es bleiben keine Fäden liegen ($($first.Faeden) → $($last.Faeden))" ($last.Faeden -lt $first.Faeden + 25)
        Test-That "Die App wird nicht langsamer ($($first.Sekunden) → $($last.Sekunden) s je Runde)" ($last.Sekunden -lt $first.Sekunden * 1.3 + 5)
    }
    else { $failures += "Nur $($rounds.Count) Runden geschafft." }
}
catch { $failures += "$_"; "FEHLER  $_"; try { Use-App "shot:$Output\Fehler Dauertest.png" list } catch { "$_" } }
finally {
    if ($player.HasExited) { $failures += "Die App ist abgestürzt (Code $($player.ExitCode))"; Get-WinEvent -FilterHashtable @{ LogName = 'Application'; Level = 2 } -MaxEvents 5 -ErrorAction SilentlyContinue | ForEach-Object { $_.Message } }
    $player, $server | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    if (Test-Path "$data\speicher.log") { Copy-Item "$data\speicher.log" "$Output\speicher.log" }
    if (Test-Path "$data\tasten.log") { Copy-Item "$data\tasten.log" "$Output\tasten.log" }
    if (Test-Path "$data\fehler.log") { Copy-Item "$data\fehler.log" "$Output\fehler-dauer.log"; $failures += 'Die App hat einen Fehler gemeldet'; Get-Content "$data\fehler.log" -Encoding UTF8 }
}
if ($failures) { "`n$($failures.Count) Fehler"; $failures; exit 1 }
"`nAlles in Ordnung nach $round Runden"
