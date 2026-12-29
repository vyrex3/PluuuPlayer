# Misst, wie lange der Start dauert und wie lange die Oberfläche bei jedem Seitenwechsel hängt. Jede Seite dreimal: zuerst neu, dann schon bekannt.
#   tempo-test.ps1 -Output C:\ergebnis [-App C:\alt\Windows\App\bin\...\PluuuPlayer.exe]
param([Parameter(Mandatory)][string]$Output, [string]$App, [string[]]$Compare)
$ErrorActionPreference = 'Stop'
$windows = Resolve-Path "$PSScriptRoot\..\.."
if (-not $App) { $App = "$windows\App\bin\Release\net10.0-windows\win-x64\PluuuPlayer.exe" }
$data = Join-Path $env:TEMP "pluuu-tempo-$PID"
New-Item -ItemType Directory -Force $Output, $data | Out-Null
function Use-App { & "$PSScriptRoot\bedienen.ps1" @args }

$server = Start-Process python -ArgumentList '-I', "`"$windows\Scripts\demo_server.py`"", '--sender', '450', '--reihen', '40', '--wuensche' -WindowStyle Hidden -PassThru
$env:PLUUU_DATEN = $data; $env:PLUUU_TRACKER = 'http://127.0.0.1:8097/tracker'
$status = 0
try {
    $player = Start-Process $App -PassThru
    for ($i = 0; $i -lt 60 -and -not (Get-Process -Id $player.Id).MainWindowTitle; $i++) { Start-Sleep -Milliseconds 500 }
    Use-App 'wait:1500' 'set:Adresse, z. B. 192.168.1.5:8096=127.0.0.1:8097' 'click:Verbinden' 'wait:1500' 'set:Benutzername=demo' 'set:Passwort=test' 'click:Anmelden' 'wait:4000'
    $found = foreach ($round in 1..3) {
        # Ein Bereich merkt sich seine Unterseite, deshalb jedes Mal zurück an den Anfang.
        Use-App 'tempo:Filme' 'tempo:Nordlicht, 2025' 'click:Zurück' 'wait:500' 'tempo:Serien' 'tempo:Hafenviertel, 2024' 'click:Zurück' 'wait:500' 'tempo:Anime' 'tempo:Live-TV' 'tempo:Programm' 'tempo:Jetzt'
        Use-App 'tempo:Erkunden' 'tempo:Wünsche' 'click:Zurück' 'wait:500' 'tempo:Einstellungen' 'tempo:Aussehen' 'click:Zurück' 'wait:500' 'tempo:Start'
    }
    $found | Group-Object Seite | ForEach-Object {
        [pscustomobject]@{ Seite = $_.Name; 'Erstes Mal (ms)' = $_.Group[0].Laengster; 'Danach (ms)' = [int](($_.Group | Select-Object -Skip 1 | Measure-Object Laengster -Average).Average); 'Summe zuerst' = $_.Group[0].Summe }
    } | Format-Table -AutoSize | Out-String -Width 160
    # Acht Sekunden nach einem Seitenwechsel räumt die App auf. Auch das soll niemand merken.
    $from = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds(); Start-Sleep -Seconds 11
    $later = @(Get-Content "$data\haenger.log" | Where-Object { $_ -match '^(\d{13}) (\d+)$' -and [long]$Matches[1] -ge $from } | ForEach-Object { [int]($_ -split ' ')[1] })
    "Aufräumen: $(if ($later) { $later -join ', ' } else { 'kein Hänger über 60' }) ms"
    Stop-Process -Id $player.Id -Force; Start-Sleep 1
    $starts = foreach ($round in 1..5) {
        Remove-Item "$data\haenger.log" -ErrorAction SilentlyContinue
        $player = Start-Process $App -PassThru; Start-Sleep -Seconds 5
        [int]((Get-Content "$data\haenger.log" | Where-Object { $_ -like 'start *' } | Select-Object -First 1) -split ' ')[1]
        Stop-Process -Id $player.Id -Force; Start-Sleep -Milliseconds 700
    }
    "Start bis zur ersten Antwort: $($starts -join ', ') ms"
    "Schritte beim letzten Start: $(@(Get-Content "$data\haenger.log" -Encoding UTF8 | Where-Object { $_ -like 'schritt *' } | ForEach-Object { $_.Substring(8) }) -join ', ')"
    # Andere Bauweisen derselben App, abwechselnd gestartet, damit sich Schwankungen des Rechners ausgleichen.
    $times = @{}
    foreach ($round in 1..7) {
        foreach ($other in @($App) + $Compare | Where-Object { $_ }) {
            Remove-Item "$data\haenger.log" -ErrorAction SilentlyContinue
            $player = Start-Process $other -PassThru
            for ($i = 0; $i -lt 60 -and -not (Test-Path "$data\haenger.log"); $i++) { Start-Sleep -Milliseconds 250 }
            Start-Sleep -Milliseconds 800
            $times[$other] = @($times[$other]) + [int](@(Get-Content "$data\haenger.log" -ErrorAction SilentlyContinue | Where-Object { $_ -like 'start *' })[0] -split ' ')[1]
            Stop-Process -Id $player.Id -Force -ErrorAction SilentlyContinue; Start-Sleep -Milliseconds 500
        }
    }
    foreach ($other in $times.Keys) { $sorted = @($times[$other] | Where-Object { $_ } | Sort-Object); '{0}: Mitte {1} ms, einzeln {2}' -f (Split-Path (Split-Path $other) -Leaf), $sorted[[int](($sorted.Count - 1) / 2)], ($sorted -join ', ') }
}
catch { "FEHLER  $_"; $status = 1; try { Use-App "shot:$Output\Fehler Tempo.png" list } catch { "$_" } }
finally { $player, $server | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue } }
exit $status
