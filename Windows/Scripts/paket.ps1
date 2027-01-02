# Baut die fertige Installationsdatei nach Windows/Ausgabe.
$ErrorActionPreference = 'Stop'
$env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
$root = Split-Path $PSScriptRoot
$dotnet = (Get-Command dotnet -ErrorAction SilentlyContinue).Source
if (-not $dotnet) { $dotnet = "$env:ProgramFiles\dotnet\dotnet.exe" }
function Invoke-Step([string]$name, [scriptblock]$step) { "== $name"; & $step; if ($LASTEXITCODE) { throw "$name ist fehlgeschlagen." } }

# MyAnimeList verbietet, diese Kennung zu veröffentlichen. Sie liegt deshalb nur auf dem PC. Ohne sie zeigt die App „noch nicht freigeschaltet“.
$malFile = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Pluuu Player Schlüssel\myanimelist.txt'
if (Test-Path $malFile) { $env:MalClientId = [IO.File]::ReadAllText($malFile).Trim() } else { Write-Warning 'Die Kennung von MyAnimeList fehlt.' }

Push-Location $root
try {
    & "$PSScriptRoot\get-libmpv.ps1"
    $version = ([xml](Get-Content Directory.Build.props)).Project.PropertyGroup.Version
    Remove-Item Ausgabe\app, Ausgabe\paket -Recurse -Force -ErrorAction SilentlyContinue
    Invoke-Step 'Tests' { & $dotnet run --project Tests }
    # .NET kommt mit, damit niemand etwas vorinstallieren muss. ReadyToRun macht den Start schneller.
    Invoke-Step 'App' { & $dotnet publish App -c Release -r win-x64 --self-contained -p:PublishReadyToRun=true -p:DebugType=none -o Ausgabe\app --nologo -v quiet }
    # Dateien zur Fehlersuche in Skia und HarfBuzz, 100 MB, die niemand braucht.
    Remove-Item Ausgabe\app\*.pdb
    Invoke-Step 'Werkzeug' { & $dotnet tool restore }
    Invoke-Step 'Installer' {
        & $dotnet vpk pack --packId PluuuPlayer --packVersion $version --packDir Ausgabe\app --mainExe PluuuPlayer.exe --packTitle 'Pluuu Player' `
            --packAuthors 'Pluuu Player' --icon App\Assets\Pluuu.ico --outputDir Ausgabe\paket --noPortable --delta None
    }
    $setup = "Ausgabe\Pluuu Player Setup $version.exe"
    Copy-Item Ausgabe\paket\PluuuPlayer-win-Setup.exe $setup -Force
    "Fertig: $((Resolve-Path $setup).Path), $([math]::Round((Get-Item $setup).Length / 1MB)) MB"
}
finally { Pop-Location }
