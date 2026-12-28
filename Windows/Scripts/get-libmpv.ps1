# Holt libmpv in der LGPL-Fassung nach Windows/libs und prüft die Prüfsumme.
# Der Anbieter löscht seine Pakete nach etwa 30 Tagen. Dann hier Fassung, Datei und Prüfsumme auf ein neues Paket setzen,
# den Player testen und die Commits in App/Assets/Lizenzen/0 Übersicht.txt anpassen. Nie das Paket ohne "lgpl" im Namen nehmen.
$ErrorActionPreference = 'Stop'
$release = '2026-12-27-5338090dfa'
$file = 'mpv-dev-lgpl-x86_64-20261227-git-5338090dfa.7z'
$sha256 = 'd9cde090c65f6ff79d756ed46b3bca0858c08f6303c064201a039510cf804ab7'

$target = Join-Path $PSScriptRoot '..\libs'
if (Test-Path (Join-Path $target 'libmpv-2.dll')) { 'libmpv ist schon da.'; return }
$work = New-Item -ItemType Directory -Force (Join-Path $env:TEMP "libmpv-$release")
$package = Join-Path $work $file
Invoke-WebRequest "https://github.com/zhongfly/mpv-winbuild/releases/download/$release/$file" -OutFile $package -UseBasicParsing
if ((Get-FileHash $package -Algorithm SHA256).Hash -ne $sha256) { throw "Die Prüfsumme von $file stimmt nicht." }
& "$env:SystemRoot\System32\tar.exe" -xf $package -C $work libmpv-2.dll
New-Item -ItemType Directory -Force $target | Out-Null
Move-Item (Join-Path $work 'libmpv-2.dll') $target
'libmpv liegt jetzt in Windows/libs.'
