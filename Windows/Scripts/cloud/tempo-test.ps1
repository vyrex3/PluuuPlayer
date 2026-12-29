# Misst, wie lange der Start dauert und wie lange die Oberfläche bei jedem Seitenwechsel hängt. Jede Seite dreimal: zuerst neu, dann schon bekannt.
#   tempo-test.ps1 -Output C:\ergebnis [-App C:\alt\Windows\App\bin\...\PluuuPlayer.exe]
param([Parameter(Mandatory)][string]$Output, [string]$App)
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
        Use-App 'tempo:Filme' 'tempo:Serien' 'tempo:Anime' 'tempo:Live-TV' 'tempo:Programm' 'tempo:Jetzt' 'tempo:Erkunden' 'tempo:Wünsche' 'tempo:Einstellungen' 'tempo:Aussehen' 'tempo:Start'
        Use-App 'click:Filme' 'wait:900' 'tempo:Nordlicht, 2025' 'click:Serien' 'wait:900' 'tempo:Hafenviertel, 2024' 'click:Serien' 'wait:600'
    }
    $found | Group-Object Seite | ForEach-Object {
        [pscustomobject]@{ Seite = $_.Name; 'Erstes Mal (ms)' = $_.Group[0].Laengster; 'Danach (ms)' = [int](($_.Group | Select-Object -Skip 1 | Measure-Object Laengster -Average).Average); 'Summe zuerst' = $_.Group[0].Summe }
    } | Format-Table -AutoSize | Out-String -Width 160
    Stop-Process -Id $player.Id -Force; Start-Sleep 1
    $starts = foreach ($round in 1..5) {
        Remove-Item "$data\haenger.log" -ErrorAction SilentlyContinue
        $player = Start-Process $App -PassThru; Start-Sleep -Seconds 5
        [int]((Get-Content "$data\haenger.log" | Where-Object { $_ -like 'start *' } | Select-Object -First 1) -split ' ')[1]
        Stop-Process -Id $player.Id -Force; Start-Sleep -Milliseconds 700
    }
    "Start bis zur ersten Antwort: $($starts -join ', ') ms"
}
catch { "FEHLER  $_"; $status = 1; try { Use-App "shot:$Output\Fehler Tempo.png" list } catch { "$_" } }
finally { $player, $server | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue } }
exit $status
