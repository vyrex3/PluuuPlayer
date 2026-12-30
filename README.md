# Pluuu Player

Jellyfin-Player für iPhone, iPad und Apple TV. Spielt die Originaldateien vom Server direkt ab. Auf Wunsch rechnet der Server sie kleiner.
Name und Kennung stehen in `project.yml`.

## Aufbau

| Ordner | Inhalt |
| --- | --- |
| `JellyfinKit/` | Verbindung zum Server: Anmeldung, Mediathek, Wiedergabeplan, Fortschritt. Mit Tests |
| `App/Shared/` | App-Logik, Ansichten, Player, Untertitel, Einstellungen |
| `App/Shared/Library/` | Kategorien (Filme, Serien, Anime, Live-TV), Titelliste für die Suche, gemerkte Listen |
| `App/Shared/Design/` | Themes, Muster, bewegte Hintergründe (`BackdropMotion.swift`) und die Seite „Aussehen“ |
| `Icon.xcassets/`, `Art.xcassets/` | App-Icon und Maskottchen |
| `IconTV.xcassets/` | Symbol in drei Ebenen und Banner für Apple TV, gezeichnet von `Scripts/appletv-icon.py` |
| `App/iOS/` | Player-Bedienung per Touch und Downloads (iPhone und iPad) |
| `App/tvOS/` | Player-Bedienung mit der Siri Remote |
| `Scripts/screenshots.sh` | Fotografiert alle Ansichten im Simulator mit Beispielinhalten |

`project.yml` beschreibt das Xcode-Projekt, [XcodeGen](https://github.com/yonaskolb/XcodeGen) erzeugt es daraus.

## Bauen ohne Mac

Jeder Push auf `main` startet `.github/workflows/build.yml`. Unter **Actions → Build → Artifacts** liegt danach
`PluuuPlayer-iOS`, die unsignierte IPA für iPhone und iPad.

Apple-TV-App und Simulator-Screenshots entstehen nur auf Wunsch: **Actions → Build → Run workflow** und dort die
Haken setzen.

AetherEngine verlangt Xcode 27, deshalb läuft der Build auf dem GitHub-Image `xcode-27`.

## Installieren

- **iPhone und iPad:** IPA unter Windows mit einem Sideloading-Programm wie Sideloadly installieren. Mit kostenloser
  Apple-ID läuft die Signatur nach 7 Tagen ab.
- **Apple TV:** `PluuuPlayer-tvOS` ist ebenfalls unsigniert und lässt sich sideloaden. Ohne Sideloading geht es über
  TestFlight (Apple Developer Program nötig).

## Formate

Die Wiedergabe übernimmt [AetherEngine](https://github.com/superuser404notfound/AetherEngine) 7.87.0.

| Format | Verhalten laut AetherEngine |
| --- | --- |
| Dolby Vision 5, 8.1, 8.4 | Ja. Profil 7 (UHD-Blu-ray) wird nach 8.1 umgewandelt |
| HDR10, HDR10+, HLG | Ja |
| Dolby Digital, Digital Plus, Atmos in Digital Plus | Unverändert weitergegeben |
| TrueHD, DTS, DTS-HD MA | Im Gerät decodiert. Wahl „DTS und TrueHD umwandeln in“: PCM (verlustfrei bis 7.1) oder Dolby Digital Plus 5.1 |
| TrueHD Atmos, DTS:X | Höhenkanäle werden berechnet und als Raumklang ausgegeben, ab iOS/tvOS 26 |
| Blu-ray-Remux | MKV und m2ts mit TrueHD, DTS-HD und PGS |
| Lautsprecher und Klang | 2.0, 5.1, 7.1, Stimmen, Nachtmodus und Raumklang für Kopfhörer. Ein Upmix von Stereo geht mit der Engine nicht, das macht der Receiver |
| Durchreichen (Apple TV) | Versuch der Engine: Dolby Digital, Plus und DTS-HD gehen unverändert an den Receiver. TrueHD bräuchte eine Schnittstelle, die Apple nicht dokumentiert, deshalb bleibt es bei PCM |
| Hochskalierung | Nur SDR, ab iOS/tvOS 26: Super Resolution, Lanczos, EWA-Lanczos oder Anime4K in zwei Stärken |

Ohne „Durchreichen“ zeigt ein Receiver nicht „TrueHD“ oder „DTS:X“ an, sondern Atmos oder Mehrkanal-PCM.

## Bekannte Lücken

- ASS-Untertitel: Farben, Schnitt und Lage oben/Mitte/unten, aber keine freie Positionierung und keine Animationen
- Untertitel fehlen im Bild-in-Bild-Fenster
- Online-Quellen ohne Unterstützung für Teilabrufe lassen sich nur in der umgewandelten Fassung des Servers spulen
- Kein Musikmodus
- Von einem anderen Gerät lassen sich Abspielen, Pause, Spulen, Sender und Lautstärke steuern, aber keine Pfeiltasten: Apple erlaubt das keiner App
- Downloads gibt es nur auf iPhone und iPad, nicht auf Apple TV

## Kategorien, Live-TV und Downloads

- **Anime** erkennt die App am Genre oder Schlagwort „Anime“, an Kennungen von AniList, AniDB oder MyAnimeList und an Mediatheken
  mit „Anime“ im Namen. Unter Filme und Serien tauchen diese Titel nicht noch einmal auf, solange der Server Genre oder Schlagwort liefert.
- **Live-TV** braucht einen eingerichteten Tuner oder eine Senderliste in Jellyfin. Zurückspulen geht bis zu zehn Minuten.
- **Downloads** laden die Originaldatei und laufen im Hintergrund weiter. Quellen, die es nur als Stream (HLS) gibt, lassen sich
  nicht laden. Ohne Verbindung merkt sich die App die Stelle und meldet sie dem Server später.

## Tracker

Benutzer melden sich in der App direkt bei Trakt, Simkl, WeTrakr, AniList und MyAnimeList an. Dafür muss Pluuu Player bei jedem
Dienst **einmal** registriert sein. Die Kennungen (Client-IDs) sind öffentlich und stehen als Repository-Variablen unter
**Settings → Secrets and variables → Actions → Variables**. Client Secrets braucht und benutzt die App nicht.

| Dienst | Registrieren | Angaben | Variable |
| --- | --- | --- | --- |
| Trakt | app.trakt.tv/settings/apps/api/new | Redirect `https://trakt.tv` | `TRAKT_CLIENT_ID` |
| Simkl | simkl.com/settings/developer | Typ „TV, devices & command line“ | `SIMKL_CLIENT_ID` |
| WeTrakr | wetrakr.com, Einstellungen, App-Schlüssel | Client-ID | `WETRAKR_CLIENT_ID` |
| AniList | anilist.co/settings/developer | Redirect `pluuuplayer://anilist` | `ANILIST_CLIENT_ID` |
| MyAnimeList | myanimelist.net/apiconfig | Typ iOS, Redirect `pluuuplayer://myanimelist` | `MAL_CLIENT_ID` |

Fehlt eine Variable, zeigt die App den Dienst als „Noch nicht freigeschaltet“.

Am Apple TV steht neben jedem Code ein QR-Code (`App/Shared/Design/QRCode.swift`), auch bei der Anmeldung am Server. AniList kennt keinen Code zum Eintippen, deshalb bietet der Apple TV selbst
eine kleine Seite im Heimnetz an (`App/tvOS/SignInServer.swift`, `JellyfinKit/Trackers/SignInPage.swift`). Mit einer zweiten Kennung bei AniList (`ANILIST_PAGE_ID`, Rückadresse
`https://anilist.co/api/v2/oauth/pin`) geht es dort ohne App. Fehlt sie, öffnet die Seite Pluuu Player auf dem iPhone, und das schickt die Anmeldung verschlüsselt über den Jellyfin-Server zurück (`JellyfinKit/Trackers/Handover.swift`, dasselbe Format wie bei Android).

## Bedienung am Apple TV

Die Bereiche stehen links an der Seite (`.sidebarAdaptable`). `Bedienung/RemoteTests.swift` drückt im Simulator die Tasten der Fernbedienung und prüft die Leiste, die Zurück-Taste, die
Auswahl der Quelle und ob eine Kamera die QR-Codes lesen kann. Das läuft am Ende von `Scripts/screenshots.sh tvOS` mit.

## Live-TV, Weiterschauen, Qualität und Liederkennung

Aufbau und Gründe stehen in `Windows/README.md` auf dem Branch `windows`. Hier liegen sie in `JellyfinKit/Sources/LiveTV.swift` und `Quality.swift`,
`JellyfinKit/Trackers/Resume.swift` und `Songs.swift`, `App/Shared/Library/LiveModel.swift`, `App/Shared/Resume.swift` und `App/Shared/Songs.swift`.

Die Liederkennung fragt zuerst Shazam (ShazamKit). Das geht nur, wenn die App mit einem bezahlten Entwicklerkonto unterschrieben und ShazamKit für ihre Kennung
eingeschaltet ist. Sonst übernimmt AudD.

## Verbinden, Watch Party, Aufnahmen und Charaktere

Aufbau und Gründe stehen in `Windows/README.md` auf dem Branch `windows`. Hier liegen sie in `JellyfinKit/Sources/Remote.swift`, `Party.swift` und `Recordings.swift`,
`JellyfinKit/Trackers/Characters.swift` und `App/Shared/Together/`. Drei Dinge sind hier anders:

- Der Player erfährt von der Watch Party über `PartyPlayer`. Kontrollzentrum, Kopfhörer und Bild-in-Bild steuern die Engine an der App vorbei, deshalb merkt
  `PlaybackController.passOn` die Abweichung und gibt sie an die Gruppe weiter.
- Im Hintergrund legt iOS die Leitung zum Server still. Beim Zurückkommen prüft die App sie (`AppModel.woke`) und steigt wieder ein.
- Zwei Fenster zugleich kann iOS nicht wechseln. Startet ein anderes Gerät einen Film, während eins offen ist, wartet er, bis es zu ist (`AppModel.present`).

`Scripts/zusammen/Zusammen.swift` prüft die Logik auf Linux gegen einen echten Jellyfin, ohne Bild und ohne Engine (Job „Watch Party und Fernsteuerung am echten Server“).

## Fenster im Player und Wünsche

Folgen, Kapitel, Info, Charaktere und Quelle liegen in `App/Shared/Player/PlayerPanel.swift`, Kapitel in `JellyfinKit/Sources/Chapters.swift`. Die Wünsche an Seerr, Radarr und Sonarr liegen in
`JellyfinKit/Trackers/Wishes.swift`, `App/Shared/Wishes.swift` und `App/Shared/Views/WishViews.swift`. Aufbau und Gründe stehen in `Windows/README.md` auf dem Branch `windows`.

## Komfort im Player (ab 0.16)
Vorschaubilder beim Spulen, Einschlaf-Timer, „Schaust du noch?“, Ton und Untertitel verschieben, Untertitel im Internet suchen, Zufällig, Trailer und Extras, mehrere Konten. Kern in
`Extras`, Gründe und Regeln stehen in `Windows/README.md` auf dem Windows-Branch.

## Erkunden

Kataloge von Trakt, Simkl, WeTrakr und AniList mit Merkliste, Vorschlägen und Suche. Aufbau und Vorgaben der Dienste stehen auf dem Branch `windows` in
`Windows/README.md`. Abfragen liegen in `JellyfinKit/Trackers/Discover.swift`, der Zustand in `App/Shared/Discover.swift`, die Seiten in
`App/Shared/Views/DiscoverViews.swift`. Auf dem iPhone öffnet das Zahnrad oben rechts die Einstellungen, denn unten ist nur Platz für fünf Bereiche.

## Vor TestFlight und App Store

- Eigene Bundle-ID in `project.yml`, Signierung im Workflow
- Vollständige Lizenztexte in die App aufnehmen, siehe
  [Hinweise von AetherEngine](https://github.com/superuser404notfound/AetherEngine/blob/main/docs/licensing.md)
- `TrueHDObjectAudio`, `DTSXObjectAudio` und `DolbyVisionFelCurves` können laut AetherEngine Patentlizenzen erfordern.
  Klären oder in `project.yml` entfernen
- `NSAllowsArbitraryLoads` erlaubt Server ohne HTTPS. Apple verlangt dafür eine Begründung
