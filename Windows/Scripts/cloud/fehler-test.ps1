# Fehler vom Server: Quick Connect, Quellen, Folgen und eine abgelaufene Anmeldung (Fehler 4, 5, 7 und 9 vom 31.12.2026). Läuft bei GitHub (windows.yml).
param([Parameter(Mandatory)][string]$Output, [Parameter(Mandatory)][string]$Videos)
$ErrorActionPreference = 'Stop'
$windows = Resolve-Path "$PSScriptRoot\..\.."
$data = Join-Path $env:TEMP "pluuu-fehler-$PID"
New-Item -ItemType Directory -Force $Output, $data | Out-Null
$failures = @()

function Use-App { & "$PSScriptRoot\bedienen.ps1" @args }
function Test-That([string]$what, [bool]$isTrue) { if ($isTrue) { "OK      $what" } else { "FEHLER  $what"; $script:failures += $what } }
function Get-Names { @(Use-App list | ForEach-Object { ($_ -split ' \| ', 2)[1] }) }
function Test-Name([string]$what, [string]$pattern) {
    for ($i = 0; $i -lt 14; $i++) { if (@((Get-Names) -match $pattern).Count) { return Test-That $what $true }; Start-Sleep -Milliseconds 700 }
    Test-That $what $false
}
function Set-Trouble([string]$query) { [void](Invoke-RestMethod "http://127.0.0.1:8097/stoerung?$query") }
function Get-Started { @(Invoke-RestMethod http://127.0.0.1:8097/berichte | ForEach-Object { $_ }).Count }
function Test-Part([string]$name, [scriptblock]$part) {
    try { & $part } catch { $script:failures += "$name`: $_"; "FEHLER  $name`: $_"; try { Use-App "shot:$Output\Fehler $name.png" list } catch { "$_" } }
    finally { Set-Trouble '' }
}

$server = Start-Process python -ArgumentList '-I', "`"$windows\Scripts\demo_server.py`"", '--videos', "`"$Videos`"" -WindowStyle Hidden -PassThru
$env:PLUUU_DATEN = $data
$env:PLUUU_TON = 'null'
$player = Start-Process "$windows\App\bin\Release\net10.0-windows\win-x64\PluuuPlayer.exe" -PassThru
try {
    for ($i = 0; $i -lt 60 -and -not (Get-Process -Id $player.Id).MainWindowTitle; $i++) { Start-Sleep -Milliseconds 500 }

    Test-Part 'Quick Connect' {
        Set-Trouble 'weg=QuickConnect/Initiate&status=500'
        Use-App 'wait:1500' 'set:Adresse, z. B. 192.168.1.5:8096=127.0.0.1:8097' 'click:Verbinden' 'wait:2000' "shot:$Output\f1 Kein Code.png"
        Test-Name 'Ohne Code steht der Grund da' 'gibt gerade keinen Code heraus.*HTTP 500'
        Set-Trouble ''
        Test-Name 'Geht es wieder, kommt der Code von selbst' '^482913$'
        Test-That 'Und der Hinweis ist weg' (-not @((Get-Names) -match 'keinen Code heraus').Count)
    }
    Use-App 'set:Benutzername=demo' 'set:Passwort=test' 'click:Anmelden' 'wait:2500'

    Test-Part 'Folgen' {
        Set-Trouble 'weg=/Episodes&status=503'
        Use-App 'click:Serien' 'wait:1500' 'click:Hafenviertel, 2024' 'wait:2500' "shot:$Output\f2 Folgen fehlen.png"
        Test-Name 'Kommen die Folgen nicht an, steht das da' 'HTTP 503'
        Set-Trouble ''
        Use-App 'click:Erneut versuchen'
        Test-Name 'Der Knopf lädt sie' '^1\. Flut abspielen$'
        Use-App 'click:Zurück' 'wait:1500'
        Set-Trouble 'weg=/Episodes&status=503'
        Use-App 'click:Hafenviertel, 2024' 'wait:2500'
        Set-Trouble ''
        Use-App 'click:Staffel 2' 'wait:1500' 'click:Staffel 1'
        Test-Name 'Auch wer die Staffel noch einmal öffnet, bekommt sie' '^1\. Flut abspielen$'
        Use-App 'click:Zurück' 'wait:1500'
    }

    Test-Part 'Quellen' {
        Use-App 'click:Filme' 'wait:1500' 'click:Nordlicht, 2025' 'wait:2000'
        Set-Trouble 'weg=Items/m1&status=500'
        $before = Get-Started
        Use-App 'click:Von vorn' 'wait:2500' "shot:$Output\f3 Quellen fehlen.png"
        Test-Name 'Kommen die Quellen nicht an, steht das da' 'HTTP 500'
        Use-App 'click:Erneut versuchen' 'wait:3000'
        Test-That '„Erneut versuchen“ startet keinen Film' ((Get-Started) -eq $before -and @((Get-Names) -eq 'Erneut versuchen').Count -gt 0)
        Set-Trouble ''
        Use-App 'click:Erneut versuchen' 'wait:2500' "shot:$Output\f4 Quellen da.png"
        Test-Name 'Danach stehen die Quellen zur Wahl' '^4K Fassung$'
        Test-That 'Auch jetzt läuft noch nichts' ((Get-Started) -eq $before)
        Use-App 'click:Schließen' 'wait:1000'
    }

    Test-Part 'Anmeldung' {
        # Eine einzelne Adresse, die ablehnt, ist noch kein Grund.
        Set-Trouble 'weg=Items/Latest&status=401'
        Use-App 'click:Start' 'wait:1000' 'click:Filme' 'wait:2500'
        Test-That 'Lehnt nur ein Weg ab, bleibt man angemeldet' (@((Get-Names) -eq 'Serien').Count -gt 0)
        Set-Trouble 'weg=*'
        # Die Listen stehen noch im Speicher. Erst eine neue Seite fragt den Server.
        Use-App 'click:Serien' 'wait:1000' 'click:Hafenviertel, 2024' 'wait:4000' "shot:$Output\f5 Abgelaufen.png"
        Test-Name 'Gilt das Token nicht mehr, steht die Anmeldung da' '^Deine Anmeldung gilt nicht mehr'
        Test-That 'Das ungültige Konto ist nicht mehr gemerkt' (-not @((Get-Names) -match 'Gemerkte Konten').Count)
        Set-Trouble ''
        Use-App 'set:Adresse, z. B. 192.168.1.5:8096=127.0.0.1:8097' 'click:Verbinden' 'wait:1500' 'set:Benutzername=demo' 'set:Passwort=test' 'click:Anmelden' 'wait:2500'
        Test-Name 'Neu anmelden geht' '^Filme$'
    }
}
catch { $failures += "$_"; "FEHLER  $_"; try { Use-App "shot:$Output\Fehler Start.png" list } catch { "$_" } }
finally {
    $player, $server | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    if (Test-Path "$data\fehler.log") { Copy-Item "$data\fehler.log" "$Output\fehler-server.log"; $failures += 'Die App hat einen Fehler gemeldet'; Get-Content "$data\fehler.log" -Encoding UTF8 }
}
if ($failures) { "`n$($failures.Count) Fehler"; exit 1 }
"`nAlles in Ordnung"
