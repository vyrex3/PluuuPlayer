# Pluuu Player für Android

Eine APK für Handy, Tablet, Fire TV und Android TV. Kotlin mit Jetpack Compose, abgespielt wird mit Media3 (ExoPlayer).
Aussehen, Texte und Logik entsprechen der Windows- und der iPhone-App.

## Aufbau

| Ordner | Inhalt |
| --- | --- |
| `kit/` | Reines Kotlin ohne Android: Jellyfin, Wiedergabeplan, Suche, Tracker. Mit Tests |
| `app/…/core/` | Zustand der App, Einstellungen, Mediathek, Downloads, Tracker |
| `app/…/design/` | Stile, bewegte Hintergründe, Figur, Knöpfe und Listen |
| `app/…/player/` | Player mit eigener Bedienung für Finger und Fernbedienung |
| `app/…/views/` | Alle Seiten |
| `Scripts/ffmpeg.sh` | Baut den Tondecoder aus FFmpeg (LGPL). Läuft nur unter Linux, also bei GitHub |
| `Scripts/symbol.py` | Zeichnet App-Symbol und Fernseher-Banner, braucht Edge |
| `Scripts/cloud/` | Prüfungen im Emulator |

## Bauen

Jeder Push auf `android` ohne `[skip ci]` im Titel startet `.github/workflows/android.yml`: Tests, Tondecoder (aus dem
Zwischenspeicher), APK, danach acht Emulatoren gleichzeitig: Handy (Android 15) und Fernseher mit Android 14, 9 und 7.1. Zwei davon („zusammen“) prüfen Watch Party,
Fernsteuerung und Aufnahmen gegen einen echten Jellyfin (`zusammen-test.py`), die übrigen gegen den Beispielserver.
Die APK liegt danach als `apk` beim Lauf, Bilder und Protokolle als `bilder-…`. Ein Durchgang dauert etwa zwölf Minuten.

- `[Test <Run-ID>]` im Titel prüft nur die APK aus jenem Lauf noch einmal, ohne neu zu bauen.
- Scheitert ein Teil mit Code 56 oder liegt eine fremde Meldung über der App, war es die Cloud. Dann mit `gh run rerun <Run-ID> --failed` wiederholen.
- Ein Push auf `android-test` läuft neben dem auf `android`, statt ihn abzubrechen.
- Getestet wird mit dem Beispielserver aus `Windows/Scripts/` und mit echten Tonproben (DTS-HD MA, TrueHD Atmos) aus der Testsammlung von FFmpeg.

Android nimmt eine neue Fassung nur an, wenn sie mit demselben Schlüssel unterschrieben ist und `versionCode` steigt. Der
Schlüssel kommt aus den Secrets `ANDROID_KEY` und `ANDROID_KEY_PASSWORD` und liegt nie im Repo. Fehlen sie, entsteht eine
Testfassung mit einem Wegwerf-Schlüssel.

## Installieren

- **Handy und Tablet** (ab Android 7): APK öffnen und „Unbekannte Apps installieren“ für den Browser oder Dateimanager erlauben.
- **Fire TV** (Fire OS 6 oder neuer): unter *Mein Fire TV* die Entwickleroptionen und dort Apps aus unbekannten Quellen
  erlauben, dann in der App „Downloader“ `github.com/vyrex3x/PluuuPlayer/releases/download/apk/pluuu.apk` eingeben.
- **Geht nicht:** Sticks mit Vega OS, denn das ist kein Android. Das sind Fire TV Stick 4K Select (2025), Fire TV Stick HD
  (2026) und Fire TV Stick 4K der 3. Generation (2026). Ebenso Sticks mit Fire OS 5 (2. Generation, 2016).

## Veröffentlichen

Die Adresse bleibt immer gleich. Eine neue Version ersetzt nur die Datei am Release mit dem Tag `apk`, danach Titel, Stand und
Prüfsumme im Text anpassen:

`gh release upload apk pluuu.apk --clobber` und `gh release edit apk --title "Pluuu Player … für Android" --notes-file text.md`

## Formate

| Format | Verhalten |
| --- | --- |
| H.264, HEVC, AV1, VP9 | Rechnet der Chip des Geräts. Was er nicht kann, wandelt der Server um |
| Dolby Vision, HDR10, HDR10+, HLG | Wenn Gerät und Bildschirm es können |
| Dolby Digital (Plus), Atmos, DTS, TrueHD | Unverändert an Fernseher oder Receiver, wenn die Verbindung es erlaubt. Sonst rechnet FFmpeg den Ton um |
| DTS für Geräte, die es nicht verstehen | Wahl „DTS umwandeln in“: PCM (rechnet das Gerät) oder Dolby Digital (rechnet der Server) |
| Lautsprecher und Klang | 2.0, 5.1, 7.1, Upmix, Stimmen und Nachtmodus rechnet `player/ShapingProcessor.kt` |
| Blu-ray-Remux | MKV mit TrueHD, DTS-HD und PGS läuft direkt. Dateien direkt von der Disc (m2ts) kann Media3 nicht lesen, die wandelt der Server um |
| Hochskalierung | Bis 1080p in SDR mit Lanczos, wenn eingeschaltet. Eine NVIDIA SHIELD rechnet mit ihrer KI selbst hoch |
| Untertitel | SRT, ASS/SSA (vereinfacht), PGS, WebVTT |

## Nur Bibliotheken ohne GPL

Die fertigen FFmpeg-Pakete für Media3 (Jellyfin, NextLib) stehen unter GPL und sind deshalb tabu. `ffmpeg.sh` baut nur
Tondecoder ohne `--enable-gpl` und bricht ab, falls sich das je ändert.

## Live-TV, Weiterschauen, Qualität und Liederkennung

Aufbau und Gründe stehen in `Windows/README.md` auf dem Branch `windows`. Hier liegen sie in `kit/…/LiveTv.kt`, `Quality.kt`, `Songs.kt` und `core/Live.kt`,
`core/Resume.kt`, `core/Songs.kt`. `player/ListeningSink.kt` behält für die Liederkennung die letzten Sekunden Ton im Arbeitsspeicher.

Fire OS 6 (Android 7.1) kennt `java.time` nicht. Deshalb ist Core Library Desugaring eingeschaltet, ohne stürzt dort alles mit Uhrzeiten ab.

## Verbinden, Watch Party, Aufnahmen und Charaktere

Aufbau und Gründe stehen ebenfalls in `Windows/README.md`. Hier liegen sie in `kit/…/Remote.kt`, `Party.kt`, `Recordings.kt` und `Characters.kt`, dazu je eine Datei
gleichen Namens in `core/`. Vom anderen Gerät kommen am Fernseher auch Pfeile und OK an: `MainActivity` macht daraus echte Tastendrücke.

## Fenster im Player und Wünsche

Folgen, Kapitel, Info, Charaktere und Quelle liegen in `player/PlayerPanel.kt`, die Wünsche an Seerr, Radarr und Sonarr in `kit/…/Wishes.kt`, `core/Wishes.kt` und `views/WishPages.kt`.
Aufbau und Gründe stehen in `Windows/README.md`. Am Fernseher steht die Auswahl gleich bei der laufenden Folge oder dem laufenden Kapitel.

`app/src/main/baselineProfiles/pluuu.txt` nennt Android den Code, den es vorab übersetzen soll. Das wirkt, sobald das Gerät einmal in Ruhe am Strom hing.
Pushes auf `dauer/…` und `tempo/…` starten den Zehn-Minuten-Test und die Startmessung mit der APK aus dem Lauf, der als `[Test 123]` im Titel steht.

## Komfort im Player (ab 0.16)
Vorschaubilder beim Spulen, Einschlaf-Timer, „Schaust du noch?“, Ton und Untertitel verschieben, Untertitel im Internet suchen, Zufällig, Trailer und Extras, mehrere Konten. Kern in
`Extras`, Gründe und Regeln stehen in `Windows/README.md` auf dem Windows-Branch.

## Erweiterte Suche & Entdecken (0.18.0)

Kern in `kit/Catalog.kt` und `core/Catalog.kt`, Ansichten in `CatalogPages.kt`. Regeln stehen in `Windows/README.md`, die Servererweiterung in `Server/`, beides auf dem Windows-Branch. Der Player
wartet nicht lange genug auf Quellen, die der Server erst beim Öffnen prüft. Deshalb hält `StreamProbe.wake` vorher bis zu zehn Minuten die Leitung.

## Erkunden

Kataloge von Trakt, Simkl, WeTrakr und AniList mit Merkliste, Vorschlägen und Suche. Aufbau und Vorgaben der Dienste stehen in `Windows/README.md`.
Abfragen liegen in `kit/…/Discover.kt`, der Zustand in `core/Discover.kt`, die Seiten in `views/DiscoverPages.kt`. Im Emulator spielt der Beispielserver die
Dienste nach: Heißt der Benutzer „demo“ und läuft der Server auf 127.0.0.1, gehen alle Anfragen dorthin, nie mit einem echten Token (`TrackerCenter.stage`).

## Anmelden am Fernseher

- Neben jedem Code steht ein QR-Code (`design/QrCode.kt`, ZXing). Beim Server führt er zu `/web/#/quickconnect?code=…`, dort steht der Code schon im Feld. Trakt nimmt ihn am Ende
  der Adresse an, Simkl und WeTrakr liefern die Adresse fertig (`DeviceCode.scanUrl`).
- AniList kennt keinen Code zum Eintippen. Deshalb bietet der Fernseher selbst eine kleine Seite im Heimnetz an (`kit/…/SignInPage.kt`, Anschluss 8765), der QR-Code führt dorthin, geschützt mit
  einem vierstelligen Code. Mit einer zweiten Kennung bei AniList (`ANILIST_PAGE_ID`, Rückadresse `https://anilist.co/api/v2/oauth/pin`) geht es dort ganz ohne App: anmelden, Text kopieren, einsetzen.
  Fehlt sie, bleibt der Weg über Pluuu Player auf dem Handy:
- Die Seite öffnet Pluuu Player auf dem Handy (`pluuuplayer://tv?…`), dort meldet man sich an, und die App schickt das Token über den
  Jellyfin-Server als `DisplayMessage` an den Fernseher. Es ist mit einem Schlüssel verschlüsselt, der nur im QR-Code steht (`kit/…/Handover.kt`, AES-256-GCM).
  Die Apple-Fassung benutzt dasselbe Format, ein festes Beispiel in den Tests beider Fassungen hält es gleich.
- Der Fernseher muss sich dafür steuern lassen dürfen, sonst bietet die Seite an, das einzuschalten.

## Noch offen

- Auf keinem echten Gerät gelaufen. Zu prüfen: eigener Server mit Online-Quellen, Dolby Vision und HDR, Durchreichen an einen Receiver,
  Tempo der bewegten Hintergründe auf älteren Fire TV Sticks (lassen sich unter „Aussehen“ abschalten)
- Anmeldung bei Trakt, Simkl, WeTrakr und AniList bis zum Ende, auch mit dem QR-Code
- Live-TV mit einem echten Anbieter
- Lossless-Schalter und Discord gibt es hier nicht
