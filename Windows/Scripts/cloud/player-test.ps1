# Prüft das Seitenfenster im Player (Folgen, Kapitel, Info, Charaktere, Quelle) und die Wünsche über Seerr, Radarr und Sonarr. Läuft bei GitHub (windows.yml).
param([Parameter(Mandatory)][string]$Output, [Parameter(Mandatory)][string]$Videos)
$ErrorActionPreference = 'Stop'
$windows = Resolve-Path "$PSScriptRoot\..\.."
$data = Join-Path $env:TEMP "pluuu-player-$PID"
New-Item -ItemType Directory -Force $Output, $data | Out-Null
$failures = @()

function Use-App { & "$PSScriptRoot\bedienen.ps1" @args }
function Test-That([string]$what, [bool]$isTrue) { if ($isTrue) { "OK      $what" } else { "FEHLER  $what"; $script:failures += $what } }
function Get-Names { @(Use-App list | ForEach-Object { ($_ -split ' \| ', 2)[1] }) }
# Baut sich die Seite gerade um, fehlt beim Auslesen manches. Dann noch einmal nachsehen.
function Test-Name([string]$what, [string]$pattern) {
    for ($i = 0; $i -lt 8; $i++) { if (@((Get-Names) -match $pattern).Count) { return Test-That $what $true }; Start-Sleep -Milliseconds 700 }
    Test-That $what $false
}
# Auch, was im Menü weiter unten steht.
function Test-Menu([string]$what, [string]$pattern) { Test-That $what (@(Use-App alle | ForEach-Object { ($_ -split ' \| ', 2)[1] } | Where-Object { $_ -match $pattern }).Count -gt 0) }
function Test-Shown([string]$what, [string[]]$wanted) { $names = Get-Names; $missing = @($wanted | Where-Object { $names -notcontains $_ }); Test-That "$what$(if ($missing) { ", es fehlt: $($missing -join ', ')" })" (-not $missing) }
# Erst der Umweg über eine Funktion macht aus der Antwort einzelne Einträge.
function Get-Wishes([int]$port) { Invoke-RestMethod "http://127.0.0.1:$port/anfragen" | ForEach-Object { $_ } }
function Get-Reports { @(Invoke-RestMethod http://127.0.0.1:8097/berichte) }
# Die App meldet Sprünge nach kurzer Zeit von selbst, darauf warten die Prüfungen.
function Wait-Report([string]$what, [scriptblock]$isRight) {
    for ($i = 0; $i -lt 28; $i++) { $last = (Get-Reports)[-1]; if ($last -and (& $isRight $last)) { return Test-That $what $true }; Start-Sleep -Milliseconds 500 }
    Test-That "$what, zuletzt: $($last.ItemId) $($last.MediaSourceId) bei $([math]::Round($last.PositionTicks / 1e7, 1)) s" $false
}
function Test-Part([string]$name, [scriptblock]$part) {
    try { & $part } catch { $script:failures += "$name`: $_"; "FEHLER  $name`: $_"; try { Use-App "shot:$Output\Fehler $name.png" list } catch { "$_" } }
}
$seconds = 1e7

$server = Start-Process python -ArgumentList '-I', "`"$windows\Scripts\demo_server.py`"", '--wuensche', '--videos', "`"$Videos`"" -WindowStyle Hidden -PassThru
$env:PLUUU_DATEN = $data
$env:PLUUU_TON = 'null'
$env:PLUUU_TRACKER = 'http://127.0.0.1:8097/tracker'
$player = Start-Process "$windows\App\bin\Release\net10.0-windows\win-x64\PluuuPlayer.exe" -PassThru
try {
    for ($i = 0; $i -lt 60 -and -not (Get-Process -Id $player.Id).MainWindowTitle; $i++) { Start-Sleep -Milliseconds 500 }
    Use-App 'wait:1500' 'set:Adresse, z. B. 192.168.1.5:8096=127.0.0.1:8097' 'click:Verbinden' 'wait:1500' 'set:Benutzername=demo' 'set:Passwort=test' 'click:Anmelden' 'wait:2500'

    Test-Part 'Film' {
        Use-App 'click:Filme' 'wait:1500' 'click:Nordlicht, 2025' 'wait:1500' 'click:Von vorn' 'wait:1500' 'click:4K Fassung' 'wait:5000' 'key:C' 'wait:1200' "shot:$Output\p1 Kapitel.png"
        Test-Shown 'Kapitel vom Server' 'Vorspann', 'Das Signal', 'Kapitel 3', 'Morgengrauen', 'Kapitel', 'Info', 'Charaktere', 'Quelle', 'Ton und Bild'
        Test-That 'Ein Film hat keinen Reiter für Folgen' ((Get-Names) -notcontains 'Folgen')
        Use-App 'click:Das Signal'
        Wait-Report 'Ein Klick springt zum Kapitel' { param($last) $last.ItemId -eq 'm1' -and $last.PositionTicks -ge 19.5 * $seconds -and $last.PositionTicks -lt 32 * $seconds }
        Use-App 'key:PageDown'
        Wait-Report 'Bild runter springt ins nächste Kapitel' { param($last) $last.PositionTicks -ge 44.5 * $seconds -and $last.PositionTicks -lt 60 * $seconds }
        Use-App 'click:Info' 'wait:900' "shot:$Output\p2 Info.png"
        Test-Shown 'Die Info zeigt Beschreibung und Format' 'Nordlicht', 'FSK-12', 'Was gerade läuft', 'Größe'
        Use-App 'click:Charaktere' 'wait:1500' "shot:$Output\p3 Rollen.png"
        Test-Shown 'Die Rollen stehen mit ihren Schauspielern da' 'Signe', 'gespielt von Mara Lindqvist', 'Dr. Hale'
        Use-App 'click:Quelle' 'wait:900' "shot:$Output\p4 Quelle.png"
        Test-Shown 'Alle Quellen stehen zur Wahl' '4K Fassung', '4K kompakt', 'Full HD', 'Für unterwegs'
        Use-App 'click:Full HD'
        Wait-Report 'Die andere Quelle läuft an derselben Stelle weiter' { param($last) $last.MediaSourceId -eq 'c' -and $last.PositionTicks -ge 44 * $seconds }
        Use-App 'wait:800' "shot:$Output\p5 Quelle gewechselt.png" 'click:Ton und Bild' 'wait:900' "shot:$Output\p6 Ton und Bild.png"
        Test-Shown 'Ton und Bild wie bisher' 'Sprache und Ton', 'Untertitel', 'Qualität', 'Tempo'
        Use-App 'click:Fertig' 'wait:700' "shot:$Output\p7 Zeitleiste.png" 'key:Escape' 'wait:1500'
    }

    Test-Part 'Serie' {
        Use-App 'click:Serien' 'wait:1500' 'click:Hafenviertel, 2024' 'wait:2000' 'click:1. Flut abspielen' 'wait:5000' 'key:E' 'wait:1800' "shot:$Output\s1 Folgen.png"
        Test-Shown 'Die Folgen der Staffel stehen im Player' '1. Flut', '2. Strandgut', '6. Anker', 'Staffel 1', 'Staffel 2'
        Use-App 'click:Staffel 2' 'wait:1200' "shot:$Output\s2 Staffel 2.png" 'click:2. Trockendock'
        Wait-Report 'Die gewählte Folge läuft' { param($last) $last.ItemId -eq 'y2' -and $last.Pfad -notlike '*Stopped' }
        Use-App 'wait:2500' "shot:$Output\s3 Andere Folge.png" 'click:Kapitel' 'wait:1200' "shot:$Output\s4 Kapitel aus der Datei.png"
        Test-Shown 'Kapitel kommen auch aus der Datei' 'Prolog', 'Kapitel 2', 'Abspann'
        Use-App 'click:Abspann'
        Wait-Report 'Auch diese Kapitel lassen sich anspringen' { param($last) $last.ItemId -eq 'y2' -and $last.PositionTicks -ge 74.5 * $seconds }
        Use-App 'click:Quelle' 'wait:800' "shot:$Output\s5 Eine Quelle.png" 'key:Escape' 'wait:600' 'key:Escape' 'wait:1500'
    }

    Test-Part 'Intro, Anzeige und Ton' {
        # Die zweite Folge hat ein Intro von 10 bis 40 Sekunden und einen Abspann von 70 bis 90.
        Use-App 'click:Serien' 'wait:1500' 'click:Hafenviertel, 2024' 'wait:2000' 'click:2. Strandgut abspielen' 'wait:4000' 'key:D1' 'wait:1500' "shot:$Output\n1 Intro.png"
        Test-Shown 'Beim Intro steht der Knopf da' 'Intro überspringen'
        Use-App 'click:Intro überspringen'
        Wait-Report 'Er springt ans Ende des Intros' { param($last) $last.ItemId -eq 'x2' -and $last.PositionTicks -ge 39.5 * $seconds -and $last.PositionTicks -lt 60 * $seconds }
        Test-That 'Danach verschwindet er' ((Get-Names) -notcontains 'Intro überspringen')
        Use-App 'click:Anzeige: Aus' 'wait:1500' 'key:M' 'wait:300' "shot:$Output\n2 Anzeige klein.png" 'click:Anzeige: Klein' 'wait:1500' 'key:M' 'wait:300' "shot:$Output\n3 Anzeige ausführlich.png"
        $names = Get-Names
        Test-That 'Die Anzeige nennt Bild, Netz und Weg' (@($names -match '^640 × 360 · MPEG-?4').Count -ge 1 -and @($names -match 'Sekunden im Voraus$').Count -ge 1 -and @($names -match '^Original').Count -ge 1)
        Test-That 'Die Datenrate steht in MBit da' (@($names -match 'MBit/s').Count -ge 1)
        Use-App 'click:Ton und Bild' 'wait:900' 'click:5.1' 'wait:2500' "shot:$Output\n4 Lautsprecher.png"
        Test-Name 'Der Ton kommt als 5.1 heraus' '→ PCM 5\.1$'
        Use-App 'click:Stereo auf alle Lautsprecher verteilen' 'wait:2500'
        Wait-Report 'Mit Upmix läuft es weiter' { param($last) $last.ItemId -eq 'x2' -and -not $last.IsPaused -and $last.PositionTicks -ge 42 * $seconds }
        Use-App 'click:7.1' 'wait:2500'
        Test-Name 'Auch 7.1 geht' '→ PCM 7\.1$'
        Use-App 'click:Nachtmodus' 'wait:1500' 'click:Filme und Serien, scharf' 'wait:2500' "shot:$Output\n5 Scharf.png"
        # Ohne Grafikkarte darf es sich wieder abschalten, sagt das dann aber.
        Test-Name 'Das Bild wird hochgerechnet' '^640×360 wird auf .* hochgerechnet|nicht hinterherkam'
        Use-App 'click:NVIDIA RTX Video' 'wait:2000'
        Test-Name 'Ohne NVIDIA-Karte sagt die App das' 'braucht es eine NVIDIA-Karte'
        Use-App 'click:Aus' 'wait:500' 'click:Stereo 2.0' 'wait:800' 'click:Automatisch' 'wait:800' 'click:Stereo auf alle Lautsprecher verteilen' 'wait:500' 'click:Nachtmodus' 'wait:2500'
        # Von selbst springen: gilt sofort, auch für den Abspann.
        Use-App 'pick:Abspann und Vorschau=Automatisch überspringen' 'wait:900' "shot:$Output\n5 Abspann.png" 'click:Kapitel' 'wait:900' 'click:Fertig' 'wait:500' 'key:D6'
        Wait-Report 'Der Abspann wird von selbst übersprungen' { param($last) $last.ItemId -eq 'x2' -and $last.PositionTicks -ge 89.5 * $seconds }
        Use-App 'click:Folgen' 'wait:1500' "shot:$Output\n6 Folgen.png"
        Test-Shown 'Der Knopf „Folgen“ zeigt alle Folgen' '1. Flut', '2. Strandgut', 'Staffel 2'
        Use-App 'key:Escape' 'wait:600' 'key:Escape' 'wait:1500'
    }

    Test-Part 'Neu in 0.16' {
        Use-App 'click:Serien' 'wait:1500' 'click:Hafenviertel, 2024' 'wait:2500' "shot:$Output\k1 Serie.png"
        Test-Shown 'Trailer, Extras und Zufällig stehen bei der Serie' 'Trailer', 'Zufällig', 'Trailer und Extras'
        Use-App 'click:Zufällig' 'wait:6000'
        $first = (Get-Reports)[-1].ItemId
        Test-That "Zufällig startet eine Folge von vorn ($first)" ($first -like 'x*' -or $first -like 'y*')
        Use-App 'key:N' 'wait:5000'
        $second = (Get-Reports)[-1].ItemId
        Test-That "Danach kommt die nächste aus der Mischung ($second)" ($second -ne $first -and $second)
        Use-App 'click:Ton und Bild' 'wait:900' 'click:In 30 Minuten' 'wait:700' "shot:$Output\k2 Timer.png"
        Test-Menu 'Der Einschlaf-Timer läuft' '^Noch (29|30) Min\.'
        Use-App 'click:Untertitel später' 'wait:600' 'click:Untertitel später' 'wait:600'
        Test-Menu 'Untertitel lassen sich verschieben' '^Untertitel zurücksetzen, jetzt \+0[.,]50 s$'
        Use-App 'click:Deutsch' 'wait:1800' "shot:$Output\k3 Untertitel.png"
        Test-Name 'Der Server findet Untertitel' 'passt genau zu dieser Datei'
        Use-App 'click:Fertig' 'wait:500' 'maus:0.5,0.4' 'maus:0.6,0.863' 'wait:2500' "shot:$Output\k6 Vorschaubild.png" 'maus:0.5,0.4'
        Test-That 'Beim Zeigen auf die Zeitleiste kommt ein Vorschaubild' (@(Invoke-RestMethod http://127.0.0.1:8097/anfragen | ForEach-Object { $_ } | Where-Object Vorschau).Count -gt 0)
        Use-App 'click:Ton und Bild' 'wait:900' 'click:Am Ende des Titels' 'wait:500' 'click:Fertig' 'wait:500' 'key:D9' 'wait:1500' 'key:Right' 'wait:16000' "shot:$Output\k4 Gute Nacht.png"
        Test-Name 'Am Ende des Titels ist Schluss' 'Gute Nacht!'
        Use-App 'click:Schließen' 'wait:1500'
        # Konten: wechseln und mit einem Klick zurück.
        Use-App 'click:Einstellungen' 'wait:1200' 'click:Konto wechseln oder hinzufügen' 'wait:1500' "shot:$Output\k5 Konten.png"
        Test-Shown 'Das Konto bleibt gemerkt' 'Gemerkte Konten'
        Use-App 'click:demo' 'wait:2500'
        Test-Shown 'Ein Klick meldet wieder an' 'Filme', 'Serien'
    }

    Test-Part 'Anime' {
        Use-App 'click:Anime' 'wait:1500' 'click:Klingen im Nebel, 2025' 'wait:2500' 'click:1. Nebelklinge abspielen' 'wait:2500' "shot:$Output\a0 Quelle wählen.png"
        # Beim Abspielen nennt der Server hier nur eine Quelle, auf der Seite der Folge stehen drei.
        Test-Shown 'Auch bei Anime lässt sich die Quelle wählen' 'Nebel WEB', 'Nebel UHD', 'Nebel OmU'
        Use-App 'click:Nebel UHD'
        Wait-Report 'Die gewählte Quelle läuft' { param($last) $last.ItemId -eq 'z1' -and $last.MediaSourceId -eq 'z1b' }
        Use-App 'wait:3000' 'key:I' 'wait:600' 'click:Quelle' 'wait:900' "shot:$Output\a0 Quelle im Player.png"
        Test-Shown 'Im Player stehen danach alle drei' 'Nebel WEB', 'Nebel UHD', 'Nebel OmU'
        # Der eigene Knopf in der Leiste führt bei Anime direkt zu den Figuren.
        Use-App 'key:Escape' 'wait:600' 'click:Charaktere ansehen' 'wait:4500' "shot:$Output\a1 Charaktere.png"
        Test-Shown 'Im Player stehen die Figuren des Anime' 'Mika Sato', 'Hauptfigur · Kräfte', 'Ren Kuroda'
        Use-App 'click:Mika Sato' 'wait:2500' "shot:$Output\a2 Figur.png"
        Test-Shown 'Eine Figur öffnet sich' 'Kräfte', 'Über die Figur', 'Akane Mori', '16.614 Mitgliedern'
        Use-App 'click:Alle Charaktere' 'wait:900'
        Test-Shown 'Zurück zur Liste' 'Ren Kuroda', 'Mika Sato'
        Use-App 'key:Escape' 'wait:600' 'key:Escape' 'wait:1500'
    }

    Test-Part 'Verbinden' {
        Use-App 'click:Erkunden' 'wait:2000' 'click:Wünsche' 'wait:1200' "shot:$Output\w1 Noch nicht verbunden.png" 'click:Jetzt verbinden' 'wait:900'
        Use-App 'set:Adresse von Radarr=127.0.0.1' 'wait:300' "shot:$Output\w2 Verbinden.png" 'click:Radarr verbinden' 'wait:2500'
        Test-That 'Ohne Schlüssel sagt die App, was fehlt' (@((Get-Names) -match 'Der Schlüssel stimmt nicht').Count -ge 1)
        Use-App 'set:API-Schlüssel von Radarr=demo-key' 'wait:300' 'click:Radarr verbinden' 'wait:2500'
        Test-Shown 'Radarr ist verbunden' 'Verbunden', 'Qualität', 'Ordner'
        Use-App 'pick:Qualität=Ultra-HD' 'wait:500' 'set:Adresse von Seerr=127.0.0.1' 'click:Mit Jellyfin verbinden' 'wait:3500' "shot:$Output\w3 Verbunden.png"
        Test-Shown 'Seerr ist ohne Passwort über Jellyfin verbunden' 'Verbunden als Demo'
        $saved = (Get-ChildItem $data -Recurse -File | Where-Object { $_.Length -lt 200KB } | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
        Test-That 'Schlüssel und Sitzung liegen nur verschlüsselt auf der Festplatte' ($saved -notmatch 'demo-key|connect\.sid')
    }

    Test-Part 'Wünschen' {
        Use-App 'click:Wünsche öffnen' 'wait:4000' "shot:$Output\w4 Wünsche.png"
        Test-Shown 'Listen, Wünsche und Downloads' 'Lädt gerade', 'Deine Wünsche', 'Gerade angesagt', 'Beliebte Filme'
        Test-That 'Was lädt, zeigt den Fortschritt' (@((Get-Names) -match '^Die leise Maschine, 2026, Lädt · \d+ %$').Count -ge 1)
        Use-App 'set:Film oder Serie suchen=berg' 'key:Return' 'wait:2000' "shot:$Output\w5 Suche.png" 'click:Der gläserne Berg, 2026' 'wait:2000' "shot:$Output\w6 Titel.png"
        Test-Shown 'Der Titel lässt sich wünschen' 'Wünschen', 'Direkt zu Radarr'
        Use-App 'click:Wünschen' 'wait:2500' "shot:$Output\w7 Gewünscht.png"
        $wanted = @(Get-Wishes 5055)
        Test-That 'Der Wunsch kam bei Seerr an' ($wanted[-1].Dienst -eq 'Seerr' -and $wanted[-1].mediaType -eq 'movie' -and $wanted[-1].mediaId -eq 1004)
        Test-That 'Ein zweites Mal geht nicht' ((Get-Names) -notcontains 'Wünschen')
        Use-App 'click:Zurück' 'wait:800' 'click:Zurück' 'wait:1500' 'set:Film oder Serie suchen=hafen' 'key:Return' 'wait:2000' 'click:Hafenviertel, 2024, Teilweise da' 'wait:2500' "shot:$Output\w8 Serie.png"
        Test-Shown 'Die Serie liegt schon zum Teil auf dem Server' 'Auf deinem Server öffnen', 'Staffel 1 · Ist da', 'Staffel 2 · 8 Folgen'
        Use-App 'click:Staffel 3 · 8 Folgen' 'wait:700' 'click:Staffel 3 wünschen' 'wait:2500' "shot:$Output\w9 Staffel.png"
        $wanted = @(Get-Wishes 5055)
        Test-That 'Nur die gewählte Staffel ist gewünscht' ($wanted[-1].mediaId -eq 2001 -and "$($wanted[-1].seasons)" -eq '3')
        Use-App 'click:Erkunden' 'wait:1500' 'click:Papierdrachen, 2022' 'wait:2500' "shot:$Output\x1 Erkunden.png" 'click:Wünschen' 'wait:2500' 'click:Direkt zu Radarr' 'wait:2500' "shot:$Output\x2 Radarr.png"
        $wanted = @(Get-Wishes 7878)
        Test-That 'Radarr bekam den Film mit der gewählten Qualität' ($wanted[-1].Dienst -eq 'Radarr' -and $wanted[-1].tmdbId -eq 1006 -and $wanted[-1].qualityProfileId -eq 4 -and $wanted[-1].addOptions.searchForMovie)
        Use-App 'click:Suche' 'wait:1200' 'set:Suche nach=papier' 'wait:2500' "shot:$Output\x3 Suche.png"
        Test-Shown 'Die Suche bietet das Wünschen an' '„papier“ wünschen'
    }

    Test-Part 'Sonarr' {
        Use-App 'click:Erkunden' 'wait:900' 'click:Erkunden' 'wait:1500' 'click:Wünsche' 'wait:1500' 'click:Verbindung einstellen' 'wait:900' 'set:Adresse von Sonarr=127.0.0.1:7878' 'set:API-Schlüssel von Sonarr=demo-key' 'wait:300' 'click:Sonarr verbinden' 'wait:2500'
        Test-That 'Radarr statt Sonarr fällt auf' (@((Get-Names) -match 'läuft Radarr, nicht Sonarr').Count -ge 1)
        Use-App 'set:Adresse von Sonarr=127.0.0.1' 'wait:300' 'click:Sonarr verbinden' 'wait:2500'
        Test-Shown 'Sonarr ist verbunden, Anime hat einen eigenen Ordner' 'Ordner für Anime'
        Use-App 'click:Zurück' 'wait:2500' "shot:$Output\y1 Serie lädt.png"
        Test-That 'Auch Serien zeigen, wie weit sie sind' (@((Get-Names) -match '^Das zweite Büro, 2025, Lädt · \d+ %$').Count -ge 1)
        Use-App 'set:Film oder Serie suchen=sternwarte' 'key:Return' 'wait:2000' 'click:Sternwarte 12, 2026' 'wait:2500' 'click:Staffel 2 · 8 Folgen' 'wait:700' "shot:$Output\y2 Titel.png" 'click:Direkt zu Sonarr' 'wait:2500' "shot:$Output\y3 Sonarr.png"
        $wanted = @(Get-Wishes 8989)
        Test-That 'Sonarr bekam nur die gewählte Staffel' ($wanted[-1].Dienst -eq 'Sonarr' -and $wanted[-1].tvdbId -eq 7006 -and "$($wanted[-1].Staffeln)" -eq '2' -and $wanted[-1].rootFolderPath -eq '/serien' -and $wanted[-1].addOptions.searchForMissingEpisodes)
        # Ohne Seerr geht beides auch direkt.
        Use-App 'click:Zurück' 'wait:800' 'click:Zurück' 'wait:1200' 'click:Verbindung einstellen' 'wait:1500' "shot:$Output\y4 Verbunden.png" 'click:Seerr trennen' 'wait:1200' 'click:Zurück' 'wait:1500' 'set:Film oder Serie suchen=n' 'key:Return' 'wait:2500' "shot:$Output\y5 Suche ohne Seerr.png"
        Test-Shown 'Die Suche findet Filme und Serien, was da ist, steht dabei' 'Nordlicht, 2025, Ist da', 'Orbit Neun, 2025, Ist da', 'Klingen im Nebel, 2025'
        Use-App 'click:Klingen im Nebel, 2025' 'wait:2000' 'click:Alle fehlenden Staffeln wünschen' 'wait:2500' "shot:$Output\y6 Anime.png"
        $wanted = @(Get-Wishes 8989)
        Test-That 'Der Anime ging in seinen Ordner' ($wanted[-1].tvdbId -eq 7101 -and "$($wanted[-1].Staffeln)" -eq '1 2 3' -and $wanted[-1].rootFolderPath -eq '/anime' -and $wanted[-1].seriesType -eq 'anime')
        Test-Shown 'Danach wird er gesucht' 'Staffel 1 · Wird gesucht'
        Use-App 'click:Zurück' 'wait:800' 'click:Zurück' 'wait:1200' 'set:Film oder Serie suchen=hafen' 'key:Return' 'wait:2000' 'click:Hafenviertel, 2024, Teilweise da' 'wait:2000' 'click:Staffel 2 · 8 Folgen' 'wait:700' 'click:Staffel 2 wünschen' 'wait:2500' "shot:$Output\y7 Staffel dazu.png"
        $wanted = @(Get-Wishes 8989)
        Test-That 'Zu einer Serie in Sonarr kommt die Staffel dazu' ($wanted[-1].name -eq 'MissingEpisodeSearch' -and $wanted[-2].tvdbId -eq 7001 -and "$($wanted[-2].Staffeln)" -eq '1 2')
    }
}
catch { $failures += "$_"; "FEHLER  $_"; try { Use-App "shot:$Output\Fehler Start.png" list } catch { "$_" } }
finally {
    $player, $server | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    if (Test-Path "$data\fehler.log") { Copy-Item "$data\fehler.log" "$Output\fehler-player.log"; $failures += 'Die App hat einen Fehler gemeldet'; Get-Content "$data\fehler.log" -Encoding UTF8 }
}
if ($failures) { "`n$($failures.Count) Fehler"; exit 1 }
"`nAlles in Ordnung"
