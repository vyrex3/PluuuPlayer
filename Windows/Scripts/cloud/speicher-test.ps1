# Misst Speicher, Rechenzeit und geladene Bilder bei einer sehr langen Startseite. Läuft bei GitHub (windows.yml).
#   speicher-test.ps1 -Output C:\ergebnis [-App C:\alt\Windows\App\bin\...\PluuuPlayer.exe] [-OnlyMeasure]
param([Parameter(Mandatory)][string]$Output, [string]$App, [switch]$OnlyMeasure)
$ErrorActionPreference = 'Stop'
$windows = Resolve-Path "$PSScriptRoot\..\.."
if (-not $App) { $App = "$windows\App\bin\Release\net10.0-windows\win-x64\PluuuPlayer.exe" }
$data = Join-Path $env:TEMP "pluuu-speicher-$PID"
New-Item -ItemType Directory -Force $Output, $data | Out-Null
$failures = @()

function Use-App { & "$PSScriptRoot\bedienen.ps1" @args }
function Test-That([string]$what, [bool]$isTrue) { if ($isTrue) { "OK      $what" } else { "FEHLER  $what"; $script:failures += $what } }
function Get-Pictures { [int](Invoke-RestMethod http://127.0.0.1:8097/bilder) }
# Wartet, bis keine Bilder mehr kommen, und misst dann.
function Measure-App([string]$name) {
    $last = -1; $still = 0
    for ($i = 0; $i -lt 60 -and $still -lt 4; $i++) { $now = Get-Pictures; if ($now -eq $last) { $still++ } else { $still = 0 }; $last = $now; Start-Sleep -Milliseconds 700 }
    $before = (Get-Process -Id $player.Id).CPU; Start-Sleep -Seconds 4; $process = Get-Process -Id $player.Id
    $result = [pscustomobject]@{ Wann = $name; Bilder = $last; MB = [int]($process.PrivateMemorySize64 / 1MB); Last = [math]::Round(($process.CPU - $before) / 4 * 100); Rechenzeit = [int]$process.CPU }
    Write-Host ('{0,-26} {1,5} Bilder  {2,5} MB  {3,4} % eines Kerns  {4,4} s Rechenzeit' -f $result.Wann, $result.Bilder, $result.MB, $result.Last, $result.Rechenzeit)
    $result
}

Add-Type -Namespace Pluuu -Name Effects -MemberDefinition '[DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint action, uint a, System.IntPtr b, uint flags);'
[void][Pluuu.Effects]::SystemParametersInfo(0x1043, 0, [IntPtr]1, 0)

$server = Start-Process python -ArgumentList '-I', "`"$windows\Scripts\demo_server.py`"", '--reihen', '87' -WindowStyle Hidden -PassThru
$env:PLUUU_DATEN = $data
$player = Start-Process $App -PassThru
try {
    for ($i = 0; $i -lt 60 -and -not (Get-Process -Id $player.Id).MainWindowTitle; $i++) { Start-Sleep -Milliseconds 500 }
    Use-App 'wait:1500' 'set:Adresse, z. B. 192.168.1.5:8096=127.0.0.1:8097' 'click:Verbinden' 'wait:1500' 'set:Benutzername=demo' 'set:Passwort=test' 'click:Anmelden' 'wait:3000'
    $start = Measure-App 'Startseite'
    Use-App "shot:$Output\s1 Start.png"
    foreach ($percent in 1..24) { Use-App "scroll:$($percent * 4)" 'wait:120' }
    Use-App 'wait:600' "shot:$Output\s2 Weit unten.png"
    $below = Measure-App 'Einmal durchgeblättert'
    Use-App 'scroll:0' 'wait:900' "shot:$Output\s3 Wieder oben.png" 'click:Filme' 'wait:2000'
    $movies = Measure-App 'Filme geöffnet'
    if (-not $OnlyMeasure) {
        Test-That "Beim Start lädt die App nur Bilder in der Nähe ($($start.Bilder) von über 1700)" ($start.Bilder -lt 120)
        Test-That "Die Startseite braucht wenig Speicher ($($start.MB) MB)" ($start.MB -lt 450)
        Test-That "Nach dem Durchblättern ist der Speicher wieder frei ($($below.MB) MB)" ($below.MB -lt 600)
    }
}
catch {
    $failures += "$_"
    "FEHLER  $_"
    try { Use-App "shot:$Output\Fehler Speicher.png" list } catch { "$_" }
}
finally {
    $player, $server | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    if (Test-Path "$data\fehler.log") { Copy-Item "$data\fehler.log" "$Output\fehler-speicher.log"; $failures += 'Die App hat einen Fehler gemeldet'; Get-Content "$data\fehler.log" -Encoding UTF8 }
}
if ($failures) { "`n$($failures.Count) Fehler"; exit 1 }
"`nSpeicherprüfung abgeschlossen"
# Getrennte Diagnose mit simulierten Antworten. Die Beobachtungen stehen im Protokoll.
dotnet run --project "$PSScriptRoot\Proben" -c Release | Tee-Object -FilePath "$Output\Proben.txt"
if ($LASTEXITCODE) { exit $LASTEXITCODE }
