# Richtet die App mit der echten Installationsdatei ein und prüft, ob sie sich selbst auf eine neuere Fassung bringt und danach wieder startet.
$ErrorActionPreference = 'Stop'
$root = Resolve-Path "$PSScriptRoot\..\.."
$props = "$root\Directory.Build.props"
$old = ([xml](Get-Content $props)).Project.PropertyGroup.Version
$parts = $old.Split('.'); $new = "$($parts[0]).$($parts[1]).$([int]$parts[2] + 1)"
$work = Join-Path $env:RUNNER_TEMP 'update'; New-Item -ItemType Directory $work, "$work\neu", "$work\daten" -Force | Out-Null
$home2 = "$env:LOCALAPPDATA\PluuuPlayer"

function Get-Installed { ([xml](Get-Content "$home2\current\sq.version")).package.metadata.version }
function Wait-For([string]$what, [scriptblock]$test, [int]$seconds) {
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) { try { if (& $test) { "  gut     $what"; return } } catch { }; Start-Sleep -Milliseconds 700 }
    throw "Nach $seconds Sekunden immer noch nicht: $what"
}

& "$root\Scripts\paket.ps1"
Copy-Item "$root\Ausgabe\Pluuu Player Setup $old.exe" "$work\setup.exe"
(Get-Content $props -Raw).Replace("<Version>$old</Version>", "<Version>$new</Version>") | Set-Content $props -Encoding utf8
& "$root\Scripts\paket.ps1"
Copy-Item "$root\Ausgabe\paket\*" "$work\neu"

Start-Process "$work\setup.exe" '--silent' -Wait
Wait-For "Installiert ist $old" { (Get-Installed) -eq $old } 60
Get-Process PluuuPlayer -ErrorAction SilentlyContinue | Stop-Process -Force
$env:PLUUU_DATEN = "$work\daten"; $env:PLUUU_UPDATES = "$work\neu"
$first = Start-Process "$home2\current\PluuuPlayer.exe" -PassThru
Wait-For "Danach ist es $new" { (Get-Installed) -eq $new } 150
Wait-For 'Die neue Fassung läuft' { $now = Get-Process PluuuPlayer -ErrorAction SilentlyContinue; $now -and $now.Id -ne $first.Id -and $now.MainWindowHandle -ne 0 } 60
Start-Sleep 8
if (-not (Get-Process PluuuPlayer -ErrorAction SilentlyContinue)) { throw 'Die neue Fassung hat sich gleich wieder beendet.' }
if (Test-Path "$work\daten\einstellungen\fehler.log") { Get-Content "$work\daten\einstellungen\fehler.log"; throw 'Es gab einen Fehler in der App.' }
'Alles bestanden'
