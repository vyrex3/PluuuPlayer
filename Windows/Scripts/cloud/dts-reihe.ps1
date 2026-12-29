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
$env:PLUUU_TON = 'null'; $env:PLUUU_MPV = "$Output\mpv.log"
$player = Start-Process "$windows\App\bin\Release\net10.0-windows\win-x64\PluuuPlayer.exe" -PassThru
try {
    for ($i = 0; $i -lt 60 -and -not (Get-Process -Id $player.Id).MainWindowTitle; $i++) { Start-Sleep -Milliseconds 500 }
    Use-App 'wait:1500' 'set:Adresse, z. B. 192.168.1.5:8096=127.0.0.1:8097' 'click:Verbinden' 'wait:1500' 'set:Benutzername=demo' 'set:Passwort=test' 'click:Anmelden' 'wait:2500'

    Use-App 'click:Einstellungen' 'wait:1500' 'pick:DTS umwandeln in=Dolby Digital 5.1' 'wait:600' 'click:Filme' 'wait:1500' 'click:Föhnsturm, 2024' 'wait:1500'
    $good = 0
    foreach ($try in 1..6) {
        $before = (Get-Reports).Count
        $clock = [Diagnostics.Stopwatch]::StartNew()
        Use-App 'click:Abspielen'
        $isRunning = Wait-Until { @(Get-Reports | Select-Object -Skip $before | Where-Object { $_.ItemId -eq 'm8' -and $_.Pfad -like '*Progress' -and $_.PositionTicks -gt 30000000 }).Count } 16
        if ($isRunning) { $good++; "OK      Start $try nach $([math]::Round($clock.Elapsed.TotalSeconds, 1)) s" }
        else { "HÄNGT   Start $try"; Use-App "shot:$Output\haengt $try.png"; Copy-Item "$Output\mpv.log" "$Output\haengt $try.log" }
        Use-App 'click:Schließen' 'wait:1200'
    }
    "$good von 6 liefen"
    if ($good -lt 6) { exit 1 }
}
finally { Stop-Process -Id $player.Id, $server.Id -Force -ErrorAction SilentlyContinue }
