# Pluuu Player für Windows

Jellyfin-Player für Windows 10 und 11 (64 Bit). Aussehen, Texte und Logik stammen aus der iPhone-App 0.6.0, der Code ist eigenständig
in C# geschrieben, denn SwiftUI und AetherEngine laufen nicht unter Windows.

## Aufbau

| Ordner | Inhalt | Vorlage |
| --- | --- | --- |
| `JellyfinKit/` | Verbindung zum Server, Reihenfolge der Quellen, Suche | `JellyfinKit/Sources/` |
| `TrackerKit/` | Trakt, Simkl, WeTrakr, AniList, MyAnimeList, Anzeige in Discord | `JellyfinKit/Trackers/`, Discord nur hier |
| `App/Core/` | Zustand der App, Einstellungen, Downloads, Bilder | `App/Shared/`, `App/iOS/Downloads/` |
| `App/Design/` | Stile, Farben, Formen, Muster, bewegte Hintergründe | `App/Shared/Design/` |
| `App/Views/` | Fenster und Seiten | `App/Shared/Views/`, `App/Shared/Library/` |
| `App/Player/` | libmpv, Wiedergabe, Bedienung | `App/Shared/Player/`, `App/iOS/PlayerControls.swift` |
| `Tests/` | Dieselben Prüfungen wie in Swift | `JellyfinKit/Tests/` |

- Oberfläche: [Avalonia](https://avaloniaui.net) (MIT). Es gibt keine XAML-Dateien. Ansichten bauen sich in `Build()` aus ihrem Zustand, wie ein
  `View` in SwiftUI, und lesen das Design über `Look.ThemeProperty` aus ihrer Umgebung.
- Player: [libmpv](https://mpv.io) in der **LGPL-Fassung**. Sie zeichnet in eine eigene Fläche im Fenster (`VideoHost`). Darüber kann Windows im
  selben Fenster nichts zeichnen, deshalb liegt die Bedienung in einem zweiten, durchsichtigen Fenster, das mitwandert (`PlayerView`).
- Aufrufe an libmpv vom Thread der Oberfläche nur asynchron, sonst können sich beide gegenseitig blockieren.

## Bauen

Nötig ist nur das .NET SDK 10 (`winget install Microsoft.DotNet.SDK.10`), kein Visual Studio.

```powershell
powershell -ExecutionPolicy Bypass -File Windows\Scripts\get-libmpv.ps1   # einmalig: holt libmpv
dotnet run --project Windows\App -c Release                              # App starten
dotnet run --project Windows\Tests                                       # Tests
powershell -ExecutionPolicy Bypass -File Windows\Scripts\paket.ps1        # Installationsdatei nach Windows\Ausgabe
```

## Ausprobieren ohne eigenen Server

`python Windows\Scripts\demo_server.py --videos ORDNER` startet einen Beispielserver mit erfundenen Titeln, Passwort `test`. `--bremse` und `--langsam`
stellen schlechte Leitungen nach. Umgebungsvariablen für Tests: `PLUUU_DATEN` legt einen eigenen Datenordner fest, `PLUUU_PROTOKOLL=1` zeigt die
Meldungen von libmpv. Einen echten Jellyfin mit freien Filmen gibt es unter `https://demo.jellyfin.org/stable` (Benutzer `demo`, ohne Passwort).

## Prüfen auf einem Cloud-Rechner

Ein Push auf `windows` **ohne** `[skip ci]` im Titel startet `.github/workflows/windows.yml`. Der Lauf baut die App bei GitHub, bedient sie dort mit
Beispielserver und nachgebautem Discord und legt Bilder und Mitschrift als `windows-ergebnis` ab. So geht auf dem eigenen PC kein zweites Fenster auf.
Die Skripte dazu liegen in `Scripts/cloud/`.

## Erkunden

- Eigener Bereich mit den Katalogen von Trakt, Simkl, WeTrakr und AniList. Oben wechselt man den Dienst. Ohne Anmeldung gibt es die öffentlichen Listen,
  mit Anmeldung dazu Merkliste, Vorschläge und Kalender.
- Abfragen und Lesen der Antworten stehen in `TrackerKit/Discover.cs`, der Zustand in `App/Core/Discover.cs`, die Seiten in `App/Views/DiscoverPages.cs`.
  Dieselben Dateien gibt es in Kotlin (`Discover.kt`) und Swift (`Discover.swift`), dazu dieselben Tests.
- `TitleMatcher` erkennt Titel auf dem eigenen Server wieder: erst an den Kennungen (IMDb, TMDB, TVDB, AniList), sonst an Name und Jahr.
- Vorgaben der Dienste: Trakt und TMDB müssen genannt werden, mit dem Hinweis, dass sie die App nicht prüfen. Reihen von Simkl tragen „Simkl“ und „Trending“
  oder „Popular“ im Titel. AniList erlaubt 30 Anfragen in der Minute, deshalb holt eine Anfrage alle Reihen. Trakt gibt Bilder nur mit `User-Agent` heraus.
- Trakt nimmt ein Erneuerungstoken nur einmal an. Tokens deshalb immer über `TrackerCenter.Token` holen, nie selbst erneuern.
- Zum Prüfen spielt `Scripts/demo_tracker.py` alle vier Dienste nach, samt Anmeldung. Mit eigenem Datenordner leitet `PLUUU_TRACKER=http://127.0.0.1:8097/tracker`
  die App dorthin um. `Scripts/cloud/erkunden-test.ps1` klickt alles durch.

## Discord

- Einstellungen, „Discord“: Aus (Vorgabe), nur der Name der App oder Titel mit Folge, Zeitleiste und Poster.
- Die App spricht direkt mit dem Discord-Programm auf demselben PC (`TrackerKit/Discord.cs`, Leitung `discord-ipc-0` bis `-9`), ohne Bibliothek und ohne
  Anmeldung. Auf dem iPhone und Apple TV gibt es diesen Weg nicht.
- Das Poster lädt Discord selbst. Weitergegeben wird deshalb nie die Adresse des eigenen Servers, sondern die der Filmdatenbank, die der Server nennt
  (`JellyfinClient.PublicPoster`, nur bekannte Datenbanken).
- Nötig ist die Application ID einer App im [Discord Developer Portal](https://discord.com/developers/applications). Ihr Name und Symbol stehen in Discord.
  Sie ist öffentlich und gehört als `DiscordClientId` in `App/PluuuPlayer.csproj`. Ohne sie steht in den Einstellungen „noch nicht freigeschaltet“.

## Formate

| Format | Verhalten |
| --- | --- |
| HDR10, HLG | Ja, wenn HDR in Windows eingeschaltet ist. Sonst Umrechnung auf SDR |
| Dolby Vision 5, 7, 8 | Umrechnung auf HDR10 oder SDR. Kein echtes Dolby-Vision-Signal, bei Profil 7 nur die Grundebene |
| Dolby Atmos, TrueHD, DTS-HD, DTS:X | Mit „Ton an Receiver durchreichen“ unverändert über HDMI. Sonst decodiert, ohne Höhenkanäle |
| Untertitel | SRT, ASS mit freier Position und Animation, PGS, DVD, WebVTT |
| Hochskalierung | Nur SDR und nur, wenn das Video kleiner als der Bildschirm ist: Lanczos oder Anime4K |

## Daten auf dem PC

| Ort | Inhalt |
| --- | --- |
| `%APPDATA%\Pluuu Player` | Einstellungen und Anmeldung. Das Token ist mit dem Windows-Konto verschlüsselt, das Passwort wird nie gespeichert |
| `%LOCALAPPDATA%\Pluuu Player Speicher` | Gemerkte Listen und Bilder, darf jederzeit gelöscht werden |
| `Videos\Pluuu Player` | Downloads, Ort in den Einstellungen änderbar |
| `%LOCALAPPDATA%\PluuuPlayer` | Die App selbst |

## Bekannte Lücken

- Die Installationsdatei ist nicht signiert. Windows warnt deshalb beim ersten Start („Weitere Informationen“, „Trotzdem ausführen“).
- Keine automatischen Updates. Velopack kann das, es fehlt nur eine Adresse für neue Fassungen.
- Downloads laufen nur, solange die App offen ist. Beim nächsten Start gehen sie an derselben Stelle weiter.
- MyAnimeList ist wie auf dem iPhone noch nicht freigeschaltet.
- Vor einer Veröffentlichung prüfen, ob libmpv wirklich keine GPL-Teile enthält, oder es selbst bauen. Der Anbieter gibt dafür keine Garantie.
