# Prüft, dass die Tasten im Player immer wirken, egal was vorher ausgewählt war. Läuft bei GitHub (windows.yml).
param([Parameter(Mandatory)][string]$Output, [Parameter(Mandatory)][string]$Videos)
$ErrorActionPreference = 'Stop'
$windows = Resolve-Path "$PSScriptRoot\..\.."
$data = Join-Path $env:TEMP "pluuu-tasten-$PID"
New-Item -ItemType Directory -Force $Output, $data | Out-Null
$failures = @()
function Use-App { & "$PSScriptRoot\bedienen.ps1" @args }
function Get-Last { @(Invoke-RestMethod http://127.0.0.1:8097/berichte | ForEach-Object { $_ })[-1] }
function Wait-Until([scriptblock]$check, [int]$limit) { for ($i = 0; $i -lt $limit * 5; $i++) { if (& $check) { return $true }; Start-Sleep -Milliseconds 200 }; $false }
function Test-That([string]$what, [bool]$isTrue) {
    if ($isTrue) { return "OK      $what" }
    $script:failures += $what
    "FEHLER  $what. Die letzten Tasten:"
    Get-Content "$data\tasten.log" -Encoding UTF8 -ErrorAction SilentlyContinue | Select-Object -Last 6 | ForEach-Object { "          $_" }
}
# Öffnet nichts selbst: prüft den schon offenen Player mit „rechts“ und Escape.
function Test-Keys([string]$when, [string]$id, [switch]$IsLive) {
    if (-not (Wait-Until { $last = Get-Last; $last -and $last.ItemId -eq $id -and $last.Pfad -notlike '*Stopped' } 25)) { return Test-That "$when`: $id läuft" $false }
    Start-Sleep -Milliseconds 1500
    if ($IsLive) {
        Use-App 'key:Down'
        Test-That "$when`: Pfeil runter schaltet um" (Wait-Until { (Get-Last).ItemId -ne $id } 8)
        Start-Sleep -Milliseconds 1500
    }
    else {
        $before = (Get-Last).PositionTicks / 1e7
        Use-App 'key:Right' 'key:Right' 'key:Right'
        Test-That "$when`: Pfeil rechts spult" (Wait-Until { (Get-Last).PositionTicks / 1e7 -gt $before + 20 } 6)
    }
    Use-App 'key:Escape'
    $isClosed = Wait-Until { (Get-Last).Pfad -like '*Stopped' } 6
    Test-That "$when`: Escape schließt den Player" $isClosed
    if (-not $isClosed) { Use-App 'click:Schließen' }
    Start-Sleep -Milliseconds 900
}

$server = Start-Process python -ArgumentList '-I', "`"$windows\Scripts\demo_server.py`"", '--videos', "`"$Videos`"" -WindowStyle Hidden -PassThru
$env:PLUUU_DATEN = $data; $env:PLUUU_TON = 'null'; $env:PLUUU_TRACKER = 'http://127.0.0.1:8097/tracker'
$player = Start-Process "$windows\App\bin\Release\net10.0-windows\win-x64\PluuuPlayer.exe" -PassThru
try {
    for ($i = 0; $i -lt 60 -and -not (Get-Process -Id $player.Id).MainWindowTitle; $i++) { Start-Sleep -Milliseconds 500 }
    Use-App 'wait:1500' 'set:Adresse, z. B. 192.168.1.5:8096=127.0.0.1:8097' 'click:Verbinden' 'wait:1500' 'set:Benutzername=demo' 'set:Passwort=test' 'click:Anmelden' 'wait:2500'
    Use-App 'click:Filme' 'wait:900' 'click:Neonregen, 2026' 'wait:900' 'click:Abspielen'
    Test-Keys 'Gleich nach dem Start' 'm4'
    Use-App 'click:Suche' 'wait:500' 'set:Suche nach=nordl' 'wait:1500' 'click:Nordlicht' 'wait:1200' 'click:Von vorn' 'wait:900' 'click:4K Fassung'
    Test-Keys 'Aus der Suche' 'm1'
    Use-App 'click:Filme' 'wait:900' 'key:Escape' 'wait:600' 'key:Escape' 'wait:900' 'click:Live-TV' 'wait:900' 'click:Nordfunk 1 einschalten'
    Test-Keys 'Nach Zurück mit Escape' 'c0' -IsLive
    Use-App 'click:Suche' 'wait:900' 'click:Einstellungen' 'wait:900' 'click:Aussehen' 'wait:900' 'click:Dark' 'wait:900' 'click:Live-TV' 'wait:900' 'click:Nordfunk 1 einschalten'
    Test-Keys 'Nach einem anderen Stil' 'c0' -IsLive
    Use-App 'click:Serien' 'wait:900' 'click:Hafenviertel, 2024' 'wait:1500' 'click:1. Flut abspielen' 'wait:5000' 'key:E' 'wait:900' 'click:2. Strandgut' 'wait:4000' 'click:Staffel 2' 'wait:900' 'click:3. Heimathafen'
    Test-That 'Eine Folge aus dem Fenster startet' (Wait-Until { (Get-Last).ItemId -eq 'y3' } 20)
    Use-App 'wait:1500' 'key:Escape' 'wait:700'
    Test-Keys 'Nach dem Fenster mit den Folgen' 'y3'
    Use-App 'key:Escape' 'wait:700' 'key:Escape' 'wait:900' 'click:Live-TV' 'wait:900' 'click:Nordfunk 1 einschalten'
    Test-Keys 'Nach der Serie mit Escape zurück' 'c0' -IsLive
    # Auf und gleich wieder zu, bevor der Film da ist.
    foreach ($wait in 100, 500, 1500) { Use-App 'click:Filme' 'wait:200' 'click:Filme' 'wait:300' 'click:Stille Wasser, 2022' 'wait:600' 'click:Abspielen' "wait:$wait" 'key:Escape' 'wait:700' }
    Use-App 'click:Live-TV' 'wait:700'
    # Schnell durchschalten, ohne auf ein Bild zu warten. Im Dauertest nahm der Player danach keine Tasten mehr an.
    foreach ($round in 1..8) {
        if ($round % 2) { Use-App 'click:Suche' 'wait:300' 'click:Suche' 'wait:300' 'set:Suche nach=nor' 'wait:500' 'click:Serien' 'wait:300' 'click:Serien' 'wait:300' 'click:Hafenviertel, 2024' 'wait:900' 'key:Escape' 'wait:600' 'key:Escape' 'wait:900' 'click:Live-TV' 'wait:700' }
        Use-App 'click:Nordfunk 1 einschalten'
        [void](Wait-Until { (Get-Last).ItemId -eq 'c0' -and (Get-Last).Pfad -notlike '*Stopped' } 20)
        Use-App 'key:Down' 'wait:250' 'key:Down' 'wait:250' 'key:Up' 'wait:250' 'key:Up' 'wait:3000' 'key:Escape'
        $isClosed = Wait-Until { (Get-Last).Pfad -like '*Stopped' -and -not (Invoke-RestMethod http://127.0.0.1:8097/sender-offen | ForEach-Object { $_ }) } 7
        Test-That "Schnelles Umschalten $round`: Escape schließt den Player" $isClosed
        if (-not $isClosed) { Use-App "shot:$Output\Haenger $round.png"; Get-Content "$data\tasten.log" -Encoding UTF8 | Select-Object -Last 12 | ForEach-Object { "          $_" }; Use-App 'key:Escape' 'wait:1500' 'click:Schließen' }
        Start-Sleep -Milliseconds 700
    }
}
catch { $failures += "$_"; "FEHLER  $_"; try { Use-App "shot:$Output\Fehler Tasten.png" list } catch { "$_" } }
finally {
    $player, $server | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    if (Test-Path "$data\tasten.log") { Copy-Item "$data\tasten.log" "$Output\tasten.log" }
    if (Test-Path "$data\fehler.log") { Copy-Item "$data\fehler.log" "$Output\fehler-tasten.log"; $failures += 'Die App hat einen Fehler gemeldet'; Get-Content "$data\fehler.log" -Encoding UTF8 }
}
if ($failures) { "`n$($failures.Count) Fehler"; exit 1 }
"`nAlles in Ordnung"
