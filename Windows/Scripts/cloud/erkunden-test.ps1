# Prüft „Erkunden" in der echten App: Anmeldung, Merkliste, Filter, Suche, Bewertung. Die Tracker spielt der Beispielserver nach.
# Am Ende entstehen Bilder mit den echten öffentlichen Listen. Läuft bei GitHub (windows.yml).
param([Parameter(Mandatory)][string]$Output)
$ErrorActionPreference = 'Stop'
$windows = Resolve-Path "$PSScriptRoot\..\.."
$data = Join-Path $env:TEMP "pluuu-erkunden-$PID"
New-Item -ItemType Directory -Force $Output, $data | Out-Null
$failures = @()

function Use-App { & "$PSScriptRoot\bedienen.ps1" @args }
function Test-That([string]$what, [bool]$isTrue) { if ($isTrue) { "OK      $what" } else { "FEHLER  $what"; $script:failures += $what } }
function Get-Names { @(Use-App list | ForEach-Object { ($_ -split ' \| ', 2)[1] }) }
function Get-Lists { Invoke-RestMethod http://127.0.0.1:8097/merkliste }
function Test-Shown([string]$what, [string[]]$wanted) { $names = Get-Names; $missing = @($wanted | Where-Object { $names -notcontains $_ }); Test-That "$what$(if ($missing) { ", es fehlt: $($missing -join ', ')" })" (-not $missing) }
function Show-Memory([string]$when) { "        $when`: $([int]((Get-Process -Id $player.Id).PrivateMemorySize64 / 1MB)) MB" }
function Start-App {
    $script:player = Start-Process "$windows\App\bin\Release\net10.0-windows\win-x64\PluuuPlayer.exe" -PassThru
    for ($i = 0; $i -lt 60 -and -not (Get-Process -Id $player.Id).MainWindowTitle; $i++) { Start-Sleep -Milliseconds 500 }
    Start-Sleep -Milliseconds 1500
}

$server = Start-Process python -ArgumentList '-I', "`"$windows\Scripts\demo_server.py`"", '--echter-anime' -WindowStyle Hidden -PassThru
$env:PLUUU_DATEN = $data
$env:PLUUU_TRACKER = 'http://127.0.0.1:8097/tracker'
try {
    Start-App
    Use-App 'set:Adresse, z. B. 192.168.1.5:8096=127.0.0.1:8097' 'click:Verbinden' 'wait:1500' 'set:Benutzername=demo' 'set:Passwort=test' 'click:Anmelden' 'wait:2500' 'click:Erkunden' 'wait:3000' "shot:$Output\e1 Ohne Anmeldung.png"
    Test-Shown 'Öffentliche Listen erscheinen ohne Anmeldung' 'Angesagte Filme', 'Angesagte Serien', 'Bei Trakt anmelden', 'Nordlicht, 2025, auf deinem Server'
    Test-That 'Ohne Anmeldung gibt es keine Merkliste' ((Get-Names) -notcontains 'Merkliste')

    Use-App 'click:Bei Trakt anmelden' 'wait:900' 'click:Bei Trakt anmelden' 'wait:4500' 'click:Zurück' 'wait:2500' "shot:$Output\e2 Trakt.png"
    Test-Shown 'Nach der Anmeldung kommen Merkliste und Vorschläge' 'Merkliste', 'Demnächst', 'Empfohlene Filme', 'Der gläserne Berg, 2026'
    Use-App 'click:Papierdrachen, 2022' 'wait:2500' "shot:$Output\e3 Titel.png"
    Test-Shown 'Die Seite eines Titels ist vollständig' 'Auf die Merkliste', 'Bewerten', 'Trailer', 'Bei Trakt ansehen', 'Nicht auf deinem Server', 'Das könnte dir auch gefallen'
    Use-App 'click:Auf die Merkliste' 'wait:1500'
    Test-That 'Der Titel steht auf der Merkliste' ((Get-Lists).Listen.trakt -contains "('movie', 6)")
    Use-App 'click:Von der Merkliste nehmen' 'wait:1500' 'click:Bewerten' 'wait:700' 'click:Mit 8 bewerten' 'wait:1500'
    $lists = Get-Lists
    Test-That 'Der Titel ist wieder herunter' ($lists.Listen.trakt -notcontains "('movie', 6)")
    Test-That 'Die Bewertung ist angekommen' ($lists.Bewertungen[-1].trakt.movies[0].rating -eq 8)
    Use-App 'click:In die Bibliothek' 'wait:1500'
    Test-That 'Der Titel kommt in die Sammlung' ((Get-Lists).Bewertungen[-1].sammlung.movies.Count -eq 1)
    Use-App 'click:Zurück' 'wait:900' 'click:Trakt-Bibliothek' 'wait:3500' "shot:$Output\e3 Bibliothek.png"
    Test-Shown 'Die Trakt-Bibliothek zeigt Sammlung, Gesehenes und eigene Listen' 'Trakt-Bibliothek', 'Deine Filme', 'Gesehene Filme', 'Bewertete Filme', 'Winterabende'
    Test-That 'Leere Listen bleiben weg' ((Get-Names) -notcontains 'Leer')
    Use-App 'click:Zurück' 'wait:900' 'click:Nordlicht, 2025, auf deinem Server' 'wait:2500'
    Test-Shown 'Die App findet den Titel auf dem Server' 'Auf deinem Server öffnen'
    Use-App 'click:Auf deinem Server öffnen' 'wait:1800'
    Test-Shown 'Der Titel öffnet sich vom Server' 'Weiter ab 42:00'

}
catch {
    $failures += "$_"; "FEHLER  $_"
    try { Use-App "shot:$Output\Fehler Erkunden.png" list } catch { "$_" }
}
try {
    Use-App 'click:Erkunden' 'wait:900' 'click:Auf meinem Server' 'wait:1200' "shot:$Output\e4 Nur mein Server.png"
    Test-That 'Der Filter zeigt nur Titel vom Server' (-not ((Get-Names) -match '^(Mitternachtsmarkt|Papierdrachen), '))
    Use-App 'click:Auf meinem Server' 'wait:900' 'set:Trakt durchsuchen=berg' 'key:Return' 'wait:1800'
    $names = Get-Names
    Test-That 'Die Suche findet nur Passendes' ($names -contains 'Der gläserne Berg, 2026' -and $names -notcontains 'Papierdrachen, 2022')
    Use-App 'click:Zurück' 'wait:900'
    foreach ($service in 'Simkl', 'WeTrakr', 'AniList') {
        Use-App "click:$service" 'wait:2500' "shot:$Output\e5 $service.png"
        Test-Shown "$service zeigt seine Listen" $(switch ($service) { 'Simkl' { 'Simkl Trending: Filme' } 'WeTrakr' { 'Beliebte Filme' } 'AniList' { 'Gerade angesagt' } })
    }
    Use-App 'click:Trakt' 'wait:900' 'click:Alle anzeigen: Angesagte Filme' 'wait:2000' "shot:$Output\e6 Alle.png" 'click:Zurück' 'wait:700' 'click:Überrasch mich!' 'wait:2200' "shot:$Output\e7 Überraschung.png"
    Test-Shown '„Überrasch mich!“ öffnet einen Titel' 'Bei Trakt ansehen'
    # Das Häkchen erscheint im Raster, ohne dass man die Seite neu laden muss.
    Use-App 'click:Filme' 'wait:1800' 'click:Neonregen, 2026' 'wait:1500' 'click:Als gesehen markieren' 'wait:1500'
    Test-Shown '„Gesehen“ kommt beim Server an' 'Als ungesehen markieren'
    Use-App 'click:Zurück' 'wait:1500' "shot:$Output\e8 Gesehen.png"
}
catch {
    $failures += "$_"; "FEHLER  $_"
    try { Use-App "shot:$Output\Fehler Erkunden 2.png" list } catch { "$_" }
}
try {
    Use-App 'click:Anime' 'wait:2000' 'click:Klingen im Nebel, 2025' 'wait:1800' 'click:Charaktere' 'wait:3500' "shot:$Output\c1 Charaktere.png"
    Test-Shown 'Der Anime zeigt seine Charaktere' 'Charaktere · 4', 'Mika Sato', 'Ren Kuroda', 'Hauptfigur · Kräfte'
    $names = Get-Names
    Test-That 'Die Kräfte der Hauptfiguren stehen auf Deutsch da' (@($names -match '^Auf Deutsch: Technique: Mist Blade\. She can turn fog into blades').Count -eq 1)
    Test-That 'Wendungen der Geschichte verrät die App nicht' (-not ($names -match 'princess'))
    Test-That 'Ohne Angaben erfindet sie nichts' ($names -contains 'Nebenfigur · kurz vorgestellt' -and $names -contains 'Nebenfigur · noch keine Beschreibung')
    Use-App 'click:Mika Sato' 'wait:2500' "shot:$Output\c2 Figur.png"
    Test-Shown 'Die Karte zeigt alles zu einer Figur' '佐藤ミカ', 'Kräfte', 'Über die Figur', 'Stimmen', 'Akane Mori', 'Japanisch', 'Deutsch', 'Rang: Captain', '16.614 Mitgliedern'
    Test-That 'Der Spoiler ist verdeckt' (-not ((Get-Names) -match 'princess|Prinzessin'))
    Use-App 'click:Spoiler zeigen' 'wait:1500' "shot:$Output\c3 Spoiler.png"
    Test-That 'Ein Klick zeigt ihn' (@((Get-Names) -match 'princess|Prinzessin').Count -ge 1)
    Use-App 'click:Schließen' 'wait:800' 'click:Folgen' 'wait:1200'
    Test-Shown 'Zurück zu den Folgen' 'Folgen', 'Charaktere'
    # Die beiden dunklen Designs, je mit Startseite und einer Titelseite
    Use-App 'click:Einstellungen' 'wait:1200' 'click:Tracker' 'wait:900' "shot:$Output\o1 Tracker.png" 'click:AniList' 'wait:900'
    # Der zweite Weg zu AniList: einen kopierten Text einsetzen. Was nicht passt, lehnt die App ab.
    if ((Get-Names) -contains 'Abmelden') { Use-App 'click:Abmelden' 'wait:900' }
    Use-App 'set:Text einsetzen=kurz' 'click:3. Mit Text anmelden' 'wait:900'
    Test-That 'Ein halber Text wird abgelehnt' (@((Get-Names) -match 'Das ist nicht der ganze Text').Count -ge 1)
    Use-App 'set:Text einsetzen=https://anilist.co/api/v2/oauth/pin#access_token=demo-tracker&token_type=Bearer' "shot:$Output\o1 AniList.png" 'click:3. Mit Text anmelden' 'wait:2500'
    Test-Shown 'Mit dem kopierten Text ist AniList angemeldet' 'Angemeldet', 'Abmelden'
    Use-App 'click:Zurück' 'wait:900' 'click:Omniphile' 'wait:1200' "shot:$Output\o2 Omniphile.png"
    Test-Shown 'Omniphile erklärt den Weg über Trakt' 'Omniphile', '1. Trakt ist hier angemeldet'
    Use-App 'click:Zurück' 'wait:700' 'click:Zurück' 'wait:900' 'click:Aussehen' 'wait:1200'
    # Der Bereich merkt sich seine Seite, nach dem Wechsel steht „Aussehen“ noch offen.
    foreach ($style in 'Dark', 'Ultra Dark') {
        Use-App "click:$style" 'wait:1500' "shot:$Output\s1 $style Aussehen.png" 'click:Start' 'wait:2500' "shot:$Output\s2 $style Start.png" 'click:Anime' 'wait:1500' "shot:$Output\s3 $style Anime.png" 'click:Einstellungen' 'wait:1000'
    }
    $colors = (Get-Content (Get-ChildItem $data -Recurse -Filter 'aussehen.json').FullName -Raw | ConvertFrom-Json)
    Test-That 'Ultra Dark ist ganz schwarz' ($colors.Colors.Background.Hex -eq 0)
    Use-App 'click:Cartoon' 'wait:800'
}
catch {
    $failures += "$_"; "FEHLER  $_"
    try { Use-App "shot:$Output\Fehler Erkunden 2.png" list } catch { "$_" }
}
finally { Stop-Process -Id $player.Id -Force -ErrorAction SilentlyContinue }

# Nur Bilder: dieselbe Seite mit den echten Listen. Fällt ein Dienst gerade aus, ist das kein Fehler der App.
try {
    Remove-Item Env:\PLUUU_TRACKER
    Remove-Item "$data\Speicher" -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item "$data\tracker.geheim" -ErrorAction SilentlyContinue
    Start-Sleep 1
    Start-App
    Show-Memory 'Speicher auf der Startseite'
    Use-App 'click:Erkunden' 'wait:7000' "shot:$Output\echt Trakt.png"
    Show-Memory 'Speicher bei Trakt'
    Use-App 'scroll:22' 'wait:2500' "shot:$Output\echt Trakt weiter.png"
    foreach ($service in 'Simkl', 'WeTrakr', 'AniList') { Use-App "click:$service" 'wait:7000' "shot:$Output\echt $service.png"; Show-Memory "Speicher bei $service" }
    # Ein echter Anime: Bilder und Texte kommen von AniList, die Übersetzung von MyMemory.
    Use-App 'click:Anime' 'wait:2500' 'click:Frieren: Nach dem Ende der Reise, 2023' 'wait:2500' 'click:Charaktere' 'wait:12000' "shot:$Output\echt Charaktere.png" 'click:Frieren' 'wait:4000' "shot:$Output\echt Figur.png" 'click:Schließen' 'wait:700' 'click:Erkunden' 'wait:1500'
    foreach ($percent in 1..12) { Use-App "scroll:$($percent * 8)" 'wait:400' }
    Show-Memory 'Speicher nach dem Durchblättern'
    Use-App 'click:Start' 'wait:20000'
    Show-Memory 'Speicher zurück auf der Startseite'
}
catch { "HINWEIS $_" }
finally {
    $player, $server | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    if (Test-Path "$data\fehler.log") { Copy-Item "$data\fehler.log" "$Output\fehler-erkunden.log"; $failures += 'Die App hat einen Fehler gemeldet'; Get-Content "$data\fehler.log" -Encoding UTF8 }
}
if ($failures) { "`n$($failures.Count) Fehler"; exit 1 }
"`nAlles in Ordnung"
