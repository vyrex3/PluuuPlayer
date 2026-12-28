# Prüft die Figur und die Animationen in der echten App und nimmt kurze Filme auf. Läuft bei GitHub (windows.yml).
param([Parameter(Mandatory)][string]$Output, [Parameter(Mandatory)][string]$Ffmpeg)
$ErrorActionPreference = 'Stop'
$windows = Resolve-Path "$PSScriptRoot\..\.."
$data = Join-Path $env:TEMP "pluuu-figur-$PID"
$frames = Join-Path $env:TEMP "pluuu-bilder-$PID"
New-Item -ItemType Directory -Force $Output, $data | Out-Null
$failures = @()

function Use-App { & "$PSScriptRoot\bedienen.ps1" @args }
function Get-Look { Start-Sleep -Milliseconds 400; Get-Content "$data\figur.json" -Raw -Encoding UTF8 | ConvertFrom-Json }
function Test-That([string]$what, [bool]$isTrue) { if ($isTrue) { "OK      $what" } else { "FEHLER  $what"; $script:failures += $what } }
# Macht aus den Bildern ein Video und meldet, wie viele davon sich unterscheiden.
function Save-Film([string]$name) {
    $different = @(Get-ChildItem "$frames\$name" -Filter *.png | Get-FileHash | Select-Object -ExpandProperty Hash -Unique).Count
    & $Ffmpeg -y -loglevel error -framerate 15 -i "$frames\$name\%04d.png" -vf 'crop=trunc(iw/2)*2:trunc(ih/2)*2' -c:v mpeg4 -q:v 3 "$Output\$name.mp4"
    $different
}

# Auf Servern sind „Animationseffekte" ausgeschaltet, dann bewegte die App nichts.
Add-Type -Namespace Native -Name System -MemberDefinition '[DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint action, uint a, System.IntPtr b, uint flags);'
[void][Native.System]::SystemParametersInfo(0x1043, 0, [IntPtr]1, 0)

$server = Start-Process python -ArgumentList '-I', "`"$windows\Scripts\demo_server.py`"" -WindowStyle Hidden -PassThru
$env:PLUUU_DATEN = $data
$player = Start-Process "$windows\App\bin\Release\net10.0-windows\win-x64\PluuuPlayer.exe" -PassThru
try {
    for ($i = 0; $i -lt 60 -and -not (Get-Process -Id $player.Id).MainWindowTitle; $i++) { Start-Sleep -Milliseconds 500 }
    Use-App 'wait:1500' "shot:$Output\f1 Anmeldung.png" 'set:Adresse, z. B. 192.168.1.5:8096=127.0.0.1:8097' 'click:Verbinden' 'wait:1500' 'set:Benutzername=demo' 'set:Passwort=test' 'click:Anmelden' "film:$frames\start=5"
    Test-That 'Die Startseite bewegt sich' ((Save-Film 'start') -gt 20)
    Use-App 'click:Figur' "film:$frames\figur=2.2" 'click:Figur' "film:$frames\figur2=2.2" 'click:Filme' "film:$frames\seite=1.5" 'click:Nordlicht, 2025' "film:$frames\detail=2"
    foreach ($name in 'figur', 'figur2', 'seite', 'detail') { Test-That "Film „$name`" bewegt sich" ((Save-Film $name) -gt 6) }
    Use-App "shot:$Output\f2 Detailseite.png" 'click:Einstellungen' 'wait:900' 'click:Deine Figur' 'wait:1200' "shot:$Output\f3 Deine Figur.png"

    Use-App 'click:Weltraum' 'wait:500' 'click:Krone' 'wait:500' 'click:Herzbrille' 'wait:500' 'click:Popcorn' 'wait:900' "shot:$Output\f4 Verkleidet.png"
    $look = Get-Look
    Test-That 'Kostüm, Krone, Herzbrille und Popcorn sind gespeichert' ($look.Costume -eq 'Space' -and $look.Head -eq 'Crown' -and $look.Glasses -eq 'Hearts' -and $look.Extra -eq 'Popcorn')
    Use-App 'set:Name der Figur=Paul' 'click:Eigene Farben' 'pick:Bewegung=Tanzt' 'pick:Größe in der Leiste=Groß' 'wait:600' "film:$frames\tanz=3"
    $look = Get-Look
    Test-That 'Name, Farben, Bewegung und Größe sind gespeichert' ($look.Name -eq 'Paul' -and $look.UsesOwnColors -and $look.Temper -eq 'Dancing' -and $look.Size -eq 'High')
    Test-That 'Die Figur tanzt' ((Save-Film 'tanz') -gt 15)
    Use-App 'click:Überrasch mich!' 'wait:1300' "shot:$Output\f5 Überraschung.png" 'click:Alles zurücksetzen' 'wait:900'
    $look = Get-Look
    Test-That 'Zurücksetzen macht alles rückgängig' ($look.Name -eq 'Pluuu' -and -not $look.Costume -and -not $look.UsesOwnColors)

    # Ohne Animationen muss alles genauso bedienbar sein.
    Use-App 'click:Zurück' 'wait:600' 'click:Aussehen' 'wait:900' 'pick:Animationen in der App=Keine' 'wait:500' 'click:Serien' 'wait:900' 'click:Start' 'wait:900' "shot:$Output\f6 Ohne Animationen.png"
    Test-That 'Die Einstellung für Animationen ist gespeichert' ((Get-Content "$data\aussehen.json" -Raw | ConvertFrom-Json).Liveliness -eq 'Off')
}
catch {
    $failures += "$_"
    "FEHLER  $_"
    try { Use-App "shot:$Output\Fehler Figur.png" list } catch { "$_" }
}
finally {
    $player, $server | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    if (Test-Path "$data\fehler.log") { Copy-Item "$data\fehler.log" "$Output\fehler-figur.log"; $failures += 'Die App hat einen Fehler gemeldet'; Get-Content "$data\fehler.log" -Encoding UTF8 }
}
if ($failures) { "`n$($failures.Count) Fehler"; exit 1 }
"`nAlles in Ordnung"
