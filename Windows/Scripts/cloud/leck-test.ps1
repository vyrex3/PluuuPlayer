# Sucht Ansichten, die nach dem Schließen im Speicher bleiben, und zeigt aus dem Speicherabbild, wer sie festhält. Läuft bei GitHub (dauer.yml).
param([Parameter(Mandatory)][string]$Output, [Parameter(Mandatory)][string]$Videos)
$ErrorActionPreference = 'Stop'
$windows = Resolve-Path "$PSScriptRoot\..\.."
$data = Join-Path $env:TEMP "pluuu-leck-$PID"
New-Item -ItemType Directory -Force $Output, $data | Out-Null
$app = "$windows\App\bin\Release\net10.0-windows\win-x64\PluuuPlayer.exe"
$failures = @()
function Use-App { & "$PSScriptRoot\bedienen.ps1" @args }
$server = Start-Process python -ArgumentList '-I', "`"$windows\Scripts\demo_server.py`"", '--videos', "`"$Videos`"" -WindowStyle Hidden -PassThru
$env:PLUUU_DATEN = $data; $env:PLUUU_TON = 'null'; $env:PLUUU_TRACKER = 'http://127.0.0.1:8097/tracker'
try {
    # Einmal anmelden, dann neu starten. Ab da liest niemand die App von außen aus.
    $player = Start-Process $app -PassThru
    for ($i = 0; $i -lt 60 -and -not (Get-Process -Id $player.Id).MainWindowTitle; $i++) { Start-Sleep -Milliseconds 500 }
    Use-App 'wait:1500' 'set:Adresse, z. B. 192.168.1.5:8096=127.0.0.1:8097' 'click:Verbinden' 'wait:1500' 'set:Benutzername=demo' 'set:Passwort=test' 'click:Anmelden' 'wait:3000'
    Stop-Process -Id $player.Id -Force; Start-Sleep 1
    $env:PLUUU_LECKS = 'selbst'
    $player = Start-Process $app -PassThru
    $log = "$data\speicher.log"
    for ($i = 0; $i -lt 260 -and -not ((Test-Path $log) -and (Select-String -Path $log -Pattern ' Fertig ' -Quiet)); $i++) { Start-Sleep -Milliseconds 500 }
    $lines = Get-Content $log -Encoding UTF8; $lines | ForEach-Object { $_.Substring(0, [math]::Min($_.Length, 420)) }
    foreach ($type in 'DetailPage', 'DesignPage', 'PlayerView', 'PlayerControls') {
        $count = if ($lines[-1] -match "\b$type (\d+)") { [int]$Matches[1] } else { 0 }
        if ($count -gt 1) { "FEHLER  $type bleibt liegen: $count"; $failures += $type } else { "OK      $type ist nach dem Schließen weg" }
    }
    $sizes = @($lines | Where-Object { $_ -match 'Player.* gesamt (\d+) MB' } | ForEach-Object { [int][regex]::Match($_, 'gesamt (\d+)').Groups[1].Value })
    if ($sizes[-1] -gt $sizes[0] + 40) { "FEHLER  Mit jedem Film wächst der Speicher: $($sizes -join ', ') MB"; $failures += 'Speicher' } else { "OK      Weitere Filme brauchen keinen weiteren Speicher ($($sizes -join ', ') MB)" }

    # Zum Vergleich: Was hält eine Seite fest, die jemand von außen ausgelesen hat?
    Stop-Process -Id $player.Id -Force; Start-Sleep 1
    $env:PLUUU_LECKS = '1'
    $player = Start-Process $app -PassThru; Start-Sleep 5
    foreach ($i in 1..3) { Use-App 'click:Filme' 'wait:700' 'click:Nordlicht, 2025' 'wait:900' 'click:Zurück' 'wait:700' }
    [GC]::Collect(); [GC]::WaitForPendingFinalizers(); Start-Sleep 13
    "Ausgelesen: $((Get-Content $log -Encoding UTF8 | Select-Object -Last 1).Substring(0, 330))"
    $isRead = $true
    if ($isRead) {
        dotnet tool install --global dotnet-dump 2>&1 | Out-Null
        $tool = "$env:USERPROFILE\.dotnet\tools\dotnet-dump.exe"
        $dump = "$env:TEMP\pluuu.dmp"
        & $tool collect -p $player.Id -o $dump --type Heap | Out-Null
        foreach ($type in @($failures) + 'DetailPage' | Where-Object { $_ -ne 'Speicher' }) {
            $list = & $tool analyze $dump -c "dumpheap -type $type" -c 'exit'
            $table = $list | Where-Object { $_ -match "^\s*([0-9a-f]+)\s+\d+\s+[\d,]+\s+PluuuPlayer\.\w+\.$type\s*$" } | Select-Object -First 1
            if (-not $table) { "Keine Tabelle für $type"; $list | Select-Object -Last 15; continue }
            $mt = [regex]::Match($table, '[0-9a-f]{8,}').Value
            $first = & $tool analyze $dump -c "dumpheap -mt $mt" -c 'exit' | Where-Object { $_ -match "^\s*([0-9a-f]{8,})\s+$mt" } | Select-Object -First 1
            $address = [regex]::Match($first, '[0-9a-f]{8,}').Value
            "`n===== Wer hält $type ($address) fest"
            & $tool analyze $dump -c "gcroot $address" -c 'exit' | Select-Object -Skip 3 -First 60 | ForEach-Object { $_.Substring(0, [math]::Min($_.Length, 230)) }
        }
    }
}
catch { $failures += "$_"; "FEHLER  $_"; try { Use-App "shot:$Output\Fehler Leck.png" } catch { "$_" } }
finally {
    $player, $server | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    if (Test-Path "$data\speicher.log") { Copy-Item "$data\speicher.log" "$Output\speicher.log" }
    if (Test-Path "$data\fehler.log") { $failures += 'Die App hat einen Fehler gemeldet'; Get-Content "$data\fehler.log" -Encoding UTF8 }
}
if ($failures) { "`n$($failures.Count) Fehler"; exit 1 }
"`nAlles in Ordnung"
