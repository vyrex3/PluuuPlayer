# Pluuu Player: Übergabe

Jellyfin-Player für iPhone, iPad und Apple TV (Swift/SwiftUI). Aufbau und Formate stehen in `README.md`.

## Umgang mit dem Nutzer
- Deutsch, einfach und kurz erklären. Hat nur Windows, keinen Mac, und ein eigenes iPhone zum Testen (Sideloadly).
  Kann auch auf dem eigenen Apple TV sideloaden.
- Bei jeder sichtbaren Änderung Bilder schicken, am besten echte Simulator-Screenshots.
- IPA und Bilder immer direkt in den Chat schicken, nicht nur verlinken.
- Ziel: erst privat, dann TestFlight, dann App Store. Deshalb nur Bibliotheken mit passender Lizenz (kein GPL).

## Bauen
- Hier lässt sich nichts kompilieren. Gebaut wird bei GitHub Actions: **öffentliches** Repo `vyrex3x/PluuuPlayer` (bis 27.12.2026 `JellyPlayer`, privat), `gh` ist angemeldet
  (`C:\Program Files\GitHub CLI\gh.exe`).
- Ablauf: Commit mit `[skip ci]` in der Nachricht, `git push`, dann
  `gh workflow run build.yml --ref main -f screenshots=false -f appletv=false` und `bash Scripts/wait-build.sh <Run-ID>` im Hintergrund.
- `screenshots=true` macht zusätzlich Bilder aller Stile (dauert etwa 15 statt 6 Minuten). Ein neuer Lauf bricht den alten ab.
- Apple TV: `-f appletv=true`, dazu `-f ios=false`, um nur Apple TV zu bauen. Mit `screenshots=true` entstehen Bilder aus dem
  Apple-TV-Simulator. Steht im Protokoll „ABGESTÜRZT", ist die App wirklich abgestürzt, der Absturzbericht liegt bei den Bildern.
- Maße und Verhalten für den Fernseher stehen gesammelt in `Metrics` (`PosterViews.swift`).
- Symbol und Banner für Apple TV nicht von Hand ändern, sondern in `Scripts/appletv-icon.py` und neu erzeugen (braucht Edge).
- Weil das Repo öffentlich ist, kosten Builds auf den normalen GitHub-Rechnern nichts. Dafür sieht jeder Code, Verlauf und
  Build-Protokolle: nie Zugangsdaten, Serveradressen oder Persönliches einchecken. Privat wären im Monat nur etwa 190 Mac-Minuten frei.
- `-f ios=false -f appletv=false` führt nur die schnellen Linux-Tests aus.
- Startet ein Lauf nicht, zeigt `gh api repos/vyrex3x/PluuuPlayer/check-runs/<Job-ID>/annotations` den Grund.
- Commit-Adresse ist die anonyme GitHub-Adresse aus der lokalen Git-Konfiguration.
- AetherEngine ist auf 7.87.0 festgelegt. API-Fragen immer am Tag 7.87.0 nachsehen, nicht an `main`.

## Tracker
- Client-IDs sind öffentlich und liegen als Repository-Variablen. Gesetzt: `TRAKT_CLIENT_ID`, `SIMKL_CLIENT_ID` (beide geprüft),
  `ANILIST_CLIENT_ID` (ungeprüft, Redirect muss `pluuuplayer://anilist` sein).
- Fehlen noch, macht der Nutzer später: `WETRAKR_CLIENT_ID`, `MAL_CLIENT_ID` (Typ iOS, Redirect `pluuuplayer://myanimelist`).
- Client Secrets braucht die App nie.

## Stand 27.12.2026, Version 0.5.0
Fertig: 12 Stile (`StyleSpec.swift`), Player gestalten, „Quelle wählen" vor dem Abspielen, Staffeln und Folgen, Schauspieler,
ähnliche Titel, Suchvorschläge, Formatanzeige, Lossless, Hochskalierung, 5 Tracker.

Noch nie auf einem echten Gerät bestätigt, hier zuerst nachfragen:
1. Spulen, Sprachen und Untertitel bei den Online-Quellen seines Servers. Vermutete Ursache: Jellyfin bis 10.10 meldet dort
   `Accept-Ranges: none`. Die App öffnet solche Quellen deshalb direkt (`Playback.swift`, `StreamProbe.swift`). Bei Problemen
   hilft das Player-Menü ganz unten: „Quelle" und „Spulen".
2. „Quelle wählen" mit den echten Quellen seines Servers.
3. Anmeldung und Eintragen bei Trakt, Simkl und AniList.
4. Dolby Vision, Atmos, DTS und Hochskalierung auf dem Gerät.
5. Apple TV: Alle Ansichten sind im Simulator geprüft, aber noch kein Film abgespielt und keine Fernbedienung benutzt.

Offen: Untertitel fehlen im Bild-in-Bild, Punkte unter „Vor TestFlight und App Store" in `README.md`.
