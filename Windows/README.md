# Pluuu Player für Windows

Jellyfin-Player für Windows 10 und 11 (64 Bit). Aussehen, Texte und Logik stammen aus der iPhone-App 0.6.0, der Code ist eigenständig
in C# geschrieben, denn SwiftUI und AetherEngine laufen nicht unter Windows.

## Aufbau

| Ordner | Inhalt | Vorlage |
| --- | --- | --- |
| `JellyfinKit/` | Verbindung zum Server, Reihenfolge der Quellen, Suche | `JellyfinKit/Sources/` |
| `TrackerKit/` | Trakt, Simkl, WeTrakr, AniList, MyAnimeList | `JellyfinKit/Trackers/` |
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
- WeTrakr und MyAnimeList sind wie auf dem iPhone noch nicht freigeschaltet.
- Vor einer Veröffentlichung prüfen, ob libmpv wirklich keine GPL-Teile enthält, oder es selbst bauen. Der Anbieter gibt dafür keine Garantie.
