# Prüft Fernsteuerung, Watch Party und Aufnahmen gegen einen echten Jellyfin-Server. Läuft bei GitHub (windows.yml).
param([Parameter(Mandatory)][string]$Output, [Parameter(Mandatory)][string]$Videos)
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
$windows = Resolve-Path "$PSScriptRoot\..\.."
# Nicht unter TEMP: Der Pfad ist dort abgekürzt (RUNNER~1), und damit findet Jellyfin keine einzige Datei.
$work = Join-Path $(if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { $env:TEMP }) "pluuu-echt-$PID"
$data = Join-Path $work 'daten'
New-Item -ItemType Directory -Force $Output, $data | Out-Null
$failures = @()

function Use-App { & "$PSScriptRoot\bedienen.ps1" @args }
function Test-That([string]$what, [bool]$isTrue) { if ($isTrue) { "OK      $what" } else { "FEHLER  $what"; $script:failures += $what } }
function Get-Names { @(Use-App list | ForEach-Object { ($_ -split ' \| ', 2)[1] }) }
function Test-Shown([string]$what, [string[]]$wanted) { $names = Get-Names; $missing = @($wanted | Where-Object { $names -notcontains $_ }); Test-That "$what$(if ($missing) { ", es fehlt: $($missing -join ', ')" })" (-not $missing) }
# Der Code ist der einzige Text aus fünf solchen Zeichen.
function Get-Code { @((Get-Names) -cmatch '^[2-9A-HJ-NP-Z]{5}$' | Where-Object { $_ -cne 'LIVE' })[0] }
function Ask([string]$path) { $answer = Invoke-RestMethod "http://127.0.0.1:8099/$path" -TimeoutSec 60; if ($answer.PSObject.Properties['Fehler'] -and $answer.Fehler) { throw "$path`: $($answer.Fehler)" }; $answer }
function Get-Log([string]$who) { @(Ask "protokoll/$who" | ForEach-Object { $_ }) }
function Wait-Until([scriptblock]$check, [int]$seconds) { for ($i = 0; $i -lt $seconds * 2; $i++) { if (& $check) { return $true }; Start-Sleep -Milliseconds 500 }; $false }
function Test-Part([string]$name, [scriptblock]$steps) {
    "`n== $name"
    try { & $steps } catch {
        $script:failures += "${name}: $_"; "FEHLER  $_"
        try { Use-App "shot:$Output\Fehler $name.png" list } catch { "$_" }
        foreach ($way in 'Schließen', 'Trennen') { try { Use-App "click:$way" 'wait:1500' } catch { "Nichts zu tun: $way" } }
    }
}

"== Jellyfin holen und starten"
Invoke-WebRequest 'https://repo.jellyfin.org/files/server/windows/latest-stable/amd64/jellyfin_12.4-amd64.zip' -OutFile "$work\jellyfin.zip" -UseBasicParsing
Expand-Archive "$work\jellyfin.zip" "$work\programm"
$program = (Get-ChildItem "$work\programm" -Recurse -Filter jellyfin.exe | Select-Object -First 1).FullName
$ffmpeg = (Get-ChildItem "$work\programm" -Recurse -Filter ffmpeg.exe -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
$server = Start-Process $program -ArgumentList '--datadir', "`"$work\jellyfin`"", '--nowebclient', '--ffmpeg', "`"$ffmpeg`"" -WindowStyle Hidden -PassThru -RedirectStandardOutput "$Output\jellyfin.txt" -RedirectStandardError "$Output\jellyfin-fehler.txt"
$helper = Start-Process python -ArgumentList '-I', "`"$PSScriptRoot\echter_server.py`"", '--medien', "`"$work\medien`"", '--videos', "`"$Videos`"" -WindowStyle Hidden -PassThru -RedirectStandardOutput "$Output\helfer.txt" -RedirectStandardError "$Output\helfer-fehler.txt"
$env:PLUUU_DATEN = $data
$env:PLUUU_TON = 'null'
$player = $null
try {
    $ready = $null
    for ($i = 0; $i -lt 240; $i++) { try { $ready = Invoke-RestMethod 'http://127.0.0.1:8099/bereit' -TimeoutSec 5; if ($ready.Bereit -or $ready.Fehler) { break } } catch { }; Start-Sleep 1 }
    if (-not $ready.Bereit) { throw "Der Server ist nicht bereit: $($ready.Fehler)" }
    'Jellyfin ist eingerichtet'
    $player = Start-Process "$windows\App\bin\Release\net10.0-windows\win-x64\PluuuPlayer.exe" -PassThru
    for ($i = 0; $i -lt 60 -and -not (Get-Process -Id $player.Id).MainWindowTitle; $i++) { Start-Sleep -Milliseconds 500 }
    Use-App 'wait:1500' 'set:Adresse, z. B. 192.168.1.5:8096=127.0.0.1:8096' 'click:Verbinden' 'wait:2000' 'set:Benutzername=nela' 'set:Passwort=test' 'click:Anmelden' 'wait:4000' "shot:$Output\e1 Start.png"

    Test-Part 'Diese App steuern lassen' {
        Test-That 'Der Server weiß, dass sich die App steuern lässt' (Wait-Until { (Ask 'stand').Steuerbar } 15)
        Ask 'fern/spiele?name=Salzwind&sekunden=30' | Out-Null
        Test-That 'Der Film startet auf Befehl eines anderen Geräts' (Wait-Until { (Ask 'stand').Titel -eq 'Salzwind' } 25)
        Test-That 'Er beginnt an der gewünschten Stelle' (Wait-Until { (Ask 'stand').Sekunden -ge 29 } 12)
        Ask 'fern/zustand?befehl=Pause' | Out-Null
        Test-That 'Pause kommt an und ist sofort gemeldet' (Wait-Until { (Ask 'stand').Pausiert -eq $true } 4)
        Ask 'fern/zustand?befehl=Seek&sekunden=70' | Out-Null
        Test-That 'Springen kommt an' (Wait-Until { [math]::Abs((Ask 'stand').Sekunden - 70) -lt 1.5 } 6)
        Ask 'fern/befehl?name=SetVolume&Volume=35' | Out-Null
        Test-That 'Die Lautstärke kommt an' (Wait-Until { (Ask 'stand').Laut -eq 35 } 5)
        Ask 'fern/zustand?befehl=Unpause' | Out-Null
        Test-That 'Weiter kommt an' (Wait-Until { (Ask 'stand').Pausiert -eq $false } 5)
        Use-App "shot:$Output\e2 Ferngesteuert.png"
        Ask 'fern/zustand?befehl=Stop' | Out-Null
        Test-That 'Beenden schließt den Player' (Wait-Until { -not (Ask 'stand').Titel } 8)
        # Punkt 09: Ein Stopp gleich hinter dem Start gilt auch, wenn der Film noch gar nicht offen ist.
        Ask 'fern/spiele?name=Salzwind&sekunden=30' | Out-Null
        Ask 'fern/zustand?befehl=Stop' | Out-Null
        Start-Sleep 5
        Test-That 'Ein Stopp gleich hinter dem Start gilt' (-not (Ask 'stand').Titel)
    }

    Test-Part 'Ein anderes Gerät steuern' {
        Use-App 'wait:1000' 'click:Verbinden' 'wait:3000' "shot:$Output\e3 Verbinden.png" 'click:Wohnzimmer TV steuern' 'wait:2500' "shot:$Output\e4 Fernbedienung leer.png" 'click:Hoch' 'wait:800' 'click:OK' 'wait:800'
        Test-That 'Pfeile und OK kommen beim Fernseher an' ((@(Get-Log 'fernseher' | Where-Object { $_.Art -eq 'Allgemein' }).Befehl -join ',') -eq 'MoveUp,Select')
        # Direkt aus der Fernbedienung: erst aus den Reihen, dann über die Suche. Bei einer Serie startet die erste offene Folge.
        function Get-Plays { @(Get-Log 'fernseher' | Where-Object { $_.Art -eq 'Play' }).Count }
        function Get-LastPlay { @(Get-Log 'fernseher' | Where-Object { $_.Art -eq 'Play' })[-1] }
        # Der Film hat zwei Fassungen. Auch für ein anderes Gerät lässt sich die Quelle wählen.
        Use-App 'click:Das Uhrwerk, 2021, sofort abspielen' 'wait:2500' "shot:$Output\e4 Quelle wählen.png"
        $second = Get-Names | Where-Object { $_ -like '*Zweite Fassung*' } | Select-Object -First 1
        Test-That 'Bei zwei Quellen fragt die App vorher' ([bool]$second -and (Get-Plays) -eq 0)
        Use-App "click:$second"
        Test-That 'Ein Film aus der Auswahl startet auf dem Fernseher' (Wait-Until { (Get-Plays) -eq 1 } 8)
        $first = Get-LastPlay
        Test-That 'Und zwar mit der gewählten Quelle' ($first.Quelle -and $first.Quelle -ne $first.Titel[0])
        Use-App 'wait:5000' "shot:$Output\e4 Auswahl läuft.png" 'click:Andere Quelle' 'wait:2500' "shot:$Output\e4 Andere Quelle.png"
        $other = Get-Names | Where-Object { $_ -like '*Uhrwerk (2021)*' -and $_ -notlike '*Zweite*' } | Select-Object -First 1
        if (-not $other) { 'Zu sehen:'; Get-Names }
        Use-App "click:$other"
        Test-That 'Während der Film läuft, lässt sich die Quelle wechseln' (Wait-Until { (Get-Plays) -eq 2 } 8)
        $last = Get-LastPlay
        Test-That "Er läuft an derselben Stelle weiter ($($last.Sekunden) s)" ($last.Quelle -ne $first.Quelle -and $last.Sekunden -ge 3)
        Ask 'fernseher/stopp' | Out-Null
        Use-App 'wait:2500' 'set:Film oder Serie suchen=hafen' 'wait:2500' "shot:$Output\e4 Suche.png" 'click:Hafenviertel, 2025, sofort abspielen'
        Test-That 'Eine Serie aus der Suche startet mit einer Folge' (Wait-Until { (Get-Plays) -eq 3 } 8)
        Test-That 'Das Suchfeld behält dabei seinen Text' ((Get-Names) -contains 'Treffer')
        Ask 'fernseher/stopp' | Out-Null
        Use-App 'wait:2000' 'click:Filme' 'wait:2500' 'click:Neonregen, 2026' 'wait:2500' "shot:$Output\e5 Film mit Ziel.png" 'click:Abspielen auf Wohnzimmer TV'
        Test-That 'Der Film startet auf dem Fernseher' (Wait-Until { (Get-Plays) -eq 4 } 8)
        Test-That 'Hier geht dabei kein Player auf' (-not (Ask 'stand').Titel)
        Use-App 'wait:3000' 'click:Wohnzimmer TV steuern' 'wait:4000' "shot:$Output\e6 Fernbedienung.png"
        Test-Shown 'In der Fernbedienung stehen Kapitel und Merken' 'Kapitel', 'Zu den Favoriten', 'Merkliste', 'Bewerten'
        # Format, Tonspuren und Einstellungen meldet der Fernseher selbst, der Server weiß davon nichts.
        Test-That 'Bild, Ton und Datei stehen da, wie der Fernseher sie meldet' (Wait-Until { $names = Get-Names; $names -contains 'Blu-ray Remux' -and $names -contains 'TrueHD Atmos 7.1 → PCM 7.1 · vom Gerät umgewandelt' -and $names -contains 'Original, direkt' } 12)
        function Test-Order([string]$row, [string]$choice, [string]$kind, [string]$value) {
            Use-App "click:$row" 'wait:900' "shot:$Output\e6 $row.png" "click:$choice"
            Test-That "$row`: $choice kommt beim Fernseher an" (Wait-Until { @(Get-Log 'fernseher' | Where-Object { $_.Art -eq 'Pluuu' -and $_.Befehl -eq $kind -and $_.Wert -eq $value }).Count -ge 1 } 8)
        }
        Test-Order 'Sprache' 'Englisch · DTS-HD MA · 5.1 · Lossless' 'tonspur' '1'
        Test-Order 'Untertitel' 'Deutsch · Erzwungen' 'untertitel' '0'
        Test-Order 'Tonausgabe' '5.1' 'ton' 'Surround51'
        Test-Order 'Hochskalieren' 'Filme und Serien, scharf' 'hochskalieren' 'sharp'
        Test-Order 'Umwandeln' '720p · 5 Mbit/s' 'qualitaet' 'Hd'
        Test-That 'Der Fernseher bestätigt das Umstellen' (Wait-Until { (Get-Names) -contains 'Vom Server umgewandelt' } 12)
        Use-App "shot:$Output\e6 Umgestellt.png"
        Use-App 'click:Zu den Favoriten' 'wait:2000'
        Test-Shown 'Der Film ist jetzt ein Favorit' 'Favorit', '„Neonregen“ ist jetzt ein Favorit.'
        $part = @((Get-Names) -match '^Kapitel: ')[1]
        Use-App "click:$part" 'wait:1500'
        Test-That "Ein Klick auf ein Kapitel springt dorthin ($part)" (@(Get-Log 'fernseher' | Where-Object { $_.Befehl -eq 'Seek' })[-1].Sekunden -ge 5)
        Use-App "shot:$Output\e6 Kapitel.png" 'click:Pause' 'wait:1500'
        Test-That 'Pause kommt beim Fernseher an' (@(Get-Log 'fernseher' | Where-Object { $_.Art -eq 'Playstate' })[-1].Befehl -eq 'PlayPause')
        Test-That 'Die Fernbedienung zeigt danach „Weiter“' (Wait-Until { (Get-Names) -contains 'Weiter' } 6)
        # Punkt 24 aus dem Fehlerbericht: Mehrmals über die Leiste geöffnet, ist es immer noch dieselbe Seite.
        foreach ($try in 1..3) { Use-App 'click:Start' 'wait:1200' 'click:Wohnzimmer TV steuern' 'wait:1500' }
        Use-App 'click:Zurück' 'wait:1500'
        Test-That 'Einmal „Zurück“ führt aus der Fernbedienung' ((Get-Names) -contains 'Andere Geräte steuern')
        Use-App 'click:Wohnzimmer TV steuern' 'wait:2500'
        Use-App 'click:30 Sekunden vor' 'wait:1500'
        $seek = @(Get-Log 'fernseher' | Where-Object { $_.Befehl -eq 'Seek' })[-1]
        Test-That "Springen kommt beim Fernseher an ($($seek.Sekunden) s)" ($seek.Sekunden -ge 45 -and $seek.Sekunden -lt 90)
        Use-App 'click:Hier weiterschauen'
        Test-That 'Der Film kommt zurück auf den PC' (Wait-Until { (Ask 'stand').Titel -eq 'Neonregen' } 20)
        Test-That 'An derselben Stelle' (Wait-Until { (Ask 'stand').Sekunden -ge 30 } 12)
        Use-App 'click:Schließen' 'wait:2000'
    }

    $code = ''
    Test-Part 'Watch Party eröffnen' {
        Use-App 'click:Verbinden' 'wait:1500' 'click:Watch Party eröffnen'
        Test-That 'Der Code erscheint' (Wait-Until { [bool](Get-Code) } 12)
        $script:code = Get-Code
        Ask "party/beitreten?code=$code" | Out-Null
        # Punkt 29: Meldungen der Party gehen auch ohne offenen Player nicht verloren.
        Test-That 'Ohne Player steht die Meldung in der Leiste' (Wait-Until { (Get-Names) -contains 'theo ist dabei' } 6)
        Test-That 'Theo erscheint in der Liste' (Wait-Until { (Get-Names) -contains 'theo' } 8)
        # Der Bereich merkt sich seine Seite. Noch einmal gedrückt, führt er an den Anfang.
        Use-App "shot:$Output\p1 Party.png" 'click:Filme' 'wait:900' 'click:Filme' 'wait:2000' 'click:Salzwind, 2024' 'wait:2500' "shot:$Output\p2 Film für alle.png"
        $button = (Get-Names) -match 'für alle$' | Select-Object -First 1
        Use-App "click:$button"
        Test-That 'Der Film startet bei beiden' (Wait-Until { $now = Ask 'stand'; $now.Titel -eq 'Salzwind' -and $now.FreundLaeuft } 30)
        Start-Sleep 8
        Use-App "shot:$Output\p3 Gemeinsam.png"
        Ask 'party/pause' | Out-Null
        Test-That 'Theos Pause hält auch hier an' (Wait-Until { (Ask 'stand').Pausiert } 5)
        Start-Sleep 1
        $now = Ask 'stand'; Test-That "Beide stehen an derselben Stelle (hier $([math]::Round($now.Sekunden, 2)), Theo $($now.Freund))" ([math]::Abs($now.Sekunden - $now.Freund) -lt 0.5)
        Ask 'party/springe?sekunden=80' | Out-Null
        Test-That 'Theos Sprung gilt auch hier' (Wait-Until { [math]::Abs((Ask 'stand').Sekunden - 80) -lt 1 } 8)
        Ask 'party/weiter' | Out-Null
        Test-That 'Danach läuft es bei beiden weiter' (Wait-Until { $now = Ask 'stand'; $now.FreundLaeuft -and -not $now.Pausiert } 12)
        Start-Sleep 5
        Use-App 'key:Space'
        Test-That 'Die Pause von hier hält Theo an' (Wait-Until { -not (Ask 'stand').FreundLaeuft } 5)
        Start-Sleep 1
        $now = Ask 'stand'; Test-That "Wieder dieselbe Stelle (hier $([math]::Round($now.Sekunden, 2)), Theo $($now.Freund))" ([math]::Abs($now.Sekunden - $now.Freund) -lt 0.5)
        Use-App 'key:Space'
        Test-That 'Weiter von hier gilt für beide' (Wait-Until { (Ask 'stand').FreundLaeuft } 8)
        Use-App 'wait:3000' 'key:Left'
        Test-That 'Ein Sprung von hier gilt für beide' (Wait-Until { @(Get-Log 'freund' | Where-Object { $_.Befehl -eq 'Seek' }).Count -ge 2 } 6)
        Test-That 'Und danach läuft es wieder' (Wait-Until { (Ask 'stand').FreundLaeuft } 10)
        Use-App 'click:Schließen' 'wait:2500'
        Test-That 'Wer den Player schließt, hält die anderen nicht auf' ((Ask 'stand').FreundLaeuft)
        Use-App 'click:Verbinden' 'wait:1000' "shot:$Output\p4 Wieder einsteigen.png" 'click:Wieder einsteigen'
        Test-That 'Wieder einsteigen öffnet den Film an der Stelle der anderen' (Wait-Until { $now = Ask 'stand'; $now.Titel -eq 'Salzwind' -and $now.FreundLaeuft -and [math]::Abs($now.Sekunden - $now.Freund) -lt 12 } 25)
        Use-App 'wait:1000' 'click:Schließen' 'wait:1500' 'click:Verbinden' 'wait:800' 'click:Party verlassen' 'wait:1500'
        Test-That 'Nach dem Verlassen ist Theo allein' (@(Ask 'party/liste' | ForEach-Object { $_ })[0].Participants.Count -eq 1)
        Ask 'party/verlassen' | Out-Null
    }

    Test-Part 'Watch Party beitreten' {
        Ask 'party/eroeffnen?code=K7M2P' | Out-Null
        Use-App 'set:Code der Watch Party=ZZZZZ' 'click:Beitreten' 'wait:2500'
        Test-That 'Ein falscher Code sagt, woran es liegt' (@((Get-Names) -match '^Zu diesem Code gibt es keine').Count -eq 1)
        Use-App 'set:Code der Watch Party=k7m 2p' 'click:Beitreten' 'wait:2500' "shot:$Output\p5 Beigetreten.png"
        Test-That 'Der Code geht auch klein geschrieben und mit Lücke' ((Get-Code) -ceq 'K7M2P')
    }

    Test-Part 'Theo sucht aus' {
        Ask 'party/spiele?name=Neonregen&sekunden=20' | Out-Null
        Test-That 'Theos Film öffnet sich hier von selbst' (Wait-Until { $now = Ask 'stand'; $now.Titel -eq 'Neonregen' -and $now.FreundLaeuft } 30)
        Start-Sleep 6
        Ask 'party/pause' | Out-Null
        Start-Sleep 2
        $now = Ask 'stand'; Test-That "Beide stehen an derselben Stelle (hier $([math]::Round($now.Sekunden, 2)), Theo $($now.Freund))" ([math]::Abs($now.Sekunden - $now.Freund) -lt 0.5)
        Use-App 'click:Schließen' 'wait:1500' 'click:Verbinden' 'wait:800' 'click:Party verlassen' 'wait:1000'
        Ask 'party/verlassen' | Out-Null
    }

    Test-Part 'Live-TV und Aufnahmen' {
        Use-App 'click:Live-TV' 'wait:5000' "shot:$Output\t1 Jetzt.png" 'click:Programm' 'wait:3500' "shot:$Output\t2 Programm.png"
        $names = Get-Names
        Test-That 'Das Programm vom echten Server ist da' (@($names -match '^Nordfunk 1, \d\d:\d\d: ').Count -ge 1)
        Test-That 'Es gibt Knöpfe für die nächsten Tage' (@($names -match '^(Mo|Di|Mi|Do|Fr|Sa|So) \d+\.\d+\.').Count -ge 3)
        Use-App 'click:Morgen' 'wait:3000' "shot:$Output\t3 Morgen.png"
        $show = @((Get-Names) -match '^Kanal Blau, \d\d:\d\d: ')[-1]
        Test-That 'Auch morgen stehen Sendungen da' ([bool]$show)
        Use-App "click:$show" 'wait:2000' "shot:$Output\t4 Sendung.png" 'click:Aufnehmen' 'wait:2500' "shot:$Output\t5 Vorgemerkt.png"
        Test-That 'Der Server hat die Aufnahme vorgemerkt' (@((Ask 'aufnahmen').Geplant).Count -eq 1)
        Use-App 'click:Schließen' 'wait:800' 'click:Heute' 'wait:1500' 'click:Jetzt' 'wait:2000' 'click:Nordfunk 1 einschalten'
        Test-That 'Der Sender läuft' (Wait-Until { (Ask 'stand').Titel -eq 'Nordfunk 1' } 40)
        Use-App 'wait:5000' 'key:M' "shot:$Output\t6 Sender.png" 'key:Down'
        Test-That 'Pfeil nach unten schaltet zum nächsten Sender' (Wait-Until { (Ask 'stand').Titel -eq 'Kanal Blau' } 30)
        Use-App 'wait:4000' 'key:Up'
        Test-That 'Pfeil nach oben schaltet zurück' (Wait-Until { (Ask 'stand').Titel -eq 'Nordfunk 1' } 30)
        Use-App 'wait:4000' 'key:M' 'click:Aufnehmen'
        Test-That 'Der Server nimmt den laufenden Sender auf' (Wait-Until { @((Ask 'aufnahmen').Geplant | Where-Object { $_.Status -eq 'InProgress' -and $_.ChannelName -eq 'Nordfunk 1' }).Count -eq 1 } 20)
        Use-App 'wait:8000' 'key:M' "shot:$Output\t7 Nimmt auf.png" 'click:Aufnahme beenden' 'wait:4000' 'click:Schließen' 'wait:2000' 'click:Aufnahmen' 'wait:4000' "shot:$Output\t8 Aufnahmen.png"
        Test-That 'Danach läuft keine Aufnahme mehr' (@((Ask 'aufnahmen').Geplant | Where-Object { $_.Status -eq 'InProgress' }).Count -eq 0)
        $names = Get-Names
        Test-That 'Die geplante Aufnahme steht in der Liste' ($names -contains 'Geplant' -and $names -contains 'Streichen')
        Use-App 'click:Streichen' 'wait:3000'
        Test-That 'Gestrichen ist sie auch beim Server weg' (@((Ask 'aufnahmen').Geplant).Count -eq 0)
    }
}
finally {
    foreach ($process in $player, $helper, $server) { if ($process -and -not $process.HasExited) { Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue } }
    foreach ($log in 'fehler.log', 'vorlesen.log') { if (Test-Path "$data\$log") { Copy-Item "$data\$log" $Output; "== $log"; Get-Content "$data\$log" -TotalCount 40 } }
    if ($failures) { '== Helfer'; Get-Content "$Output\helfer-fehler.txt" -Tail 20; '== Jellyfin'; Get-Content "$Output\jellyfin.txt" -Tail 40 }
}
"`n$(if ($failures) { "$($failures.Count) Fehler:`n - $($failures -join "`n - ")" } else { 'Alles bestanden' })"
exit [int]($failures.Count -gt 0)
