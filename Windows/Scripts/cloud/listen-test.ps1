# Favoriten, Filter, Sammlungen, Playlists, ganze Staffel gesehen und die Suche nach Folgen (0.17.0). Läuft bei GitHub (windows.yml).
param([Parameter(Mandatory)][string]$Output, [Parameter(Mandatory)][string]$Videos)
$ErrorActionPreference = 'Stop'
$windows = Resolve-Path "$PSScriptRoot\..\.."
$data = Join-Path $env:TEMP "pluuu-listen-$PID"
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

    Use-App 'wait:1500' 'set:Adresse, z. B. 192.168.1.5:8096=127.0.0.1:8097' 'click:Verbinden' 'wait:1500' 'set:Benutzername=demo' 'set:Passwort=test' 'click:Anmelden' 'wait:2500'

    Test-Part 'Favoriten' {
        Use-App 'click:Filme' 'wait:1500' 'click:Nordlicht, 2025' 'wait:2000' 'click:Zu den Favoriten' 'wait:1500' "shot:$Output\g1 Herz.png"
        Test-That 'Das Herz kommt am Server an' (@(Invoke-RestMethod http://127.0.0.1:8097/favoriten | ForEach-Object { $_ }) -contains 'm1')
        Test-Name 'Der Knopf zeigt es' '^Aus den Favoriten nehmen$'
        Use-App 'click:Favoriten' 'wait:2000' "shot:$Output\g2 Favoriten.png"
        Test-Name 'Der Film steht unter Favoriten' '^Nordlicht, 2025$'
        Test-Name 'Playlists stehen dort' '^Filmabend am Freitag'
        Test-Name 'Sammlungen auch' '^Neon-Sammlung'
        Test-That 'Musiklisten fehlen' (-not @((Get-Names) -match 'Laufrunde').Count)
        Use-App 'click:Filmabend am Freitag, 2025' 'wait:1500' "shot:$Output\g3 Playlist.png"
        Test-Name 'Eine Playlist lässt sich ganz abspielen' '^Alle abspielen$'
        Test-Name 'Und zeigt ihre Filme' '^Der letzte Zug, 2024$'
    }

    Test-Part 'Filter' {
        Use-App 'click:Filme' 'wait:1500'
        if (@((Get-Names) -eq 'Von vorn').Count) { Use-App 'click:Filme' 'wait:1500' }
        Use-App 'click:Nach Stand filtern: Gesehen?' 'wait:800' 'click:Gesehen' 'wait:2000' "shot:$Output\g4 Gesehen.png"
        Test-Name 'Nur Gesehenes bleibt' '^Salzwind, 2023$'
        Test-That 'Ungesehenes fehlt' (-not @((Get-Names) -match '^Neonregen').Count)
        Use-App 'click:Zurücksetzen' 'wait:2000' 'click:Nach Altersfreigabe filtern: Altersfreigabe' 'wait:800' "shot:$Output\g4b Altersfreigabe.png" 'click:FSK-12' 'wait:2000'
        Test-Name 'Nach Altersfreigabe bleibt nur der passende Film' '^Nordlicht, 2025$'
        Test-That 'Andere fehlen' (-not @((Get-Names) -match '^Neonregen').Count)
        Use-App 'click:Zurücksetzen' 'wait:2000' 'click:Nach Jahr filtern: Jahr' 'wait:800' 'click:2026' 'wait:2000' "shot:$Output\g4c Jahr.png"
        Test-Name 'Auch nach dem Jahr' '^Neonregen, 2026$'
        Test-That 'Ältere fehlen' (-not @((Get-Names) -match '^Nordlicht').Count)
        Use-App 'click:Zurücksetzen' 'wait:2000'
        Test-Name 'Zurücksetzen zeigt wieder alles' '^Neonregen, 2026$'
        Use-App 'click:Ordner' 'wait:1500' 'click:Beliebte Filme' 'wait:2000' 'click:Nach Stand filtern: Gesehen?' 'wait:800' 'click:Ungesehen' 'wait:2000' "shot:$Output\g5 Ordner.png"
        Test-Name 'Auch Ordner lassen sich filtern' '^Neonregen, 2026$'
        Test-That 'Gesehenes fehlt dort' (-not @((Get-Names) -match '^Salzwind').Count)
    }

    Test-Part 'Staffel' {
        Use-App 'click:Serien' 'wait:1500' 'click:Hafenviertel, 2024' 'wait:2500' 'click:Staffel als gesehen markieren' 'wait:1000' "shot:$Output\g6 Rückfrage.png"
        Test-Name 'Vorher fragt die App nach' 'Das gilt für alle Folgen'
        Use-App 'click:Gesehen' 'wait:2500' "shot:$Output\g7 Staffel gesehen.png"
        Test-Name 'Danach ist die Staffel gesehen' '^Staffel ist gesehen$'
    }

    Test-Part 'Suche' {
        Use-App 'click:Suche' 'wait:1000' 'set:Suche nach=naruto 5' 'wait:2500' "shot:$Output\g8 Suche.png"
        Test-Name 'Die durchgezählte Folge wird gefunden' '^Folge 5$'
        Use-App 'click:Folge 5' 'wait:2000' 'click:Abspielen' 'wait:5000' "shot:$Output\g9 Datei gefunden.png"
        $played = @(Invoke-RestMethod http://127.0.0.1:8097/berichte | ForEach-Object { $_ } | Where-Object { $_.ItemId -eq 'nb5' })
        Test-That 'Abgespielt wird die Datei des anderen Eintrags' ($played.Count -gt 0)
    }
}
catch { $failures += "$_"; "FEHLER  $_"; try { Use-App "shot:$Output\Listen Start.png" list } catch { "$_" } }
finally {
    $player, $server | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    if (Test-Path "$data\fehler.log") { Copy-Item "$data\fehler.log" "$Output\listen-server.log"; $failures += 'Die App hat einen Fehler gemeldet'; Get-Content "$data\fehler.log" -Encoding UTF8 }
}
if ($failures) { "`n$($failures.Count) Fehler"; exit 1 }
"`nAlles in Ordnung"
