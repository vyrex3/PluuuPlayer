# Pluuu Player für Samsung Smart TV

Tizen-Web-App (HTML/CSS/JS) für Samsung-Fernseher. Version 0.23.1, gleicher Name und gleiches Cartoon-Design wie die anderen Pluuu-Player-Apps.

Die App spricht mit deinem Jellyfin-Server: Anmeldung, Startseite, Mediathek, Suche, Detailseiten und Wiedergabe. Auf dem Fernseher läuft das Bild über die Samsung-AVPlay-Schnittstelle, im Browser über HTML5-Video. Direct Play wird zuerst versucht, sonst wandelt Jellyfin nach HLS um.

## Installation wie bei Nuvio (TizenBrew)

TizenBrew installiert Apps ohne Tizen Studio. Der PC-Installer von TizenBrew kümmert sich um den Entwicklermodus und das Samsung-Zertifikat.

1. TizenBrew auf dem Fernseher installieren: [TizenBrew](https://github.com/reisxd/TizenBrew) bzw. die Anleitung auf der TizenBrew-Seite. Am PC den TizenBrew-Installer starten, die IP des Fernsehers eintragen und den Anweisungen folgen.
2. TizenBrew auf dem Fernseher öffnen.
3. Ein GitHub-Modul hinzufügen und genau diesen Namen eintragen:

   `vyrex3/PluuuPlayerTizen`

4. Das Modul **Pluuu Player** installieren.
5. Pluuu Player in TizenBrew starten, Serveradresse eintragen und anmelden (Passwort oder Quick Connect).

Solange das eigene Modul-Repo noch nicht öffentlich ist, liegt die App in diesem Repo unter `tizen/`. TizenBrew erwartet das Modul aber im **Wurzelverzeichnis** eines eigenen Repos, nicht in einem Unterordner.

## Was das öffentliche Modul-Repo enthalten muss

Lege ein öffentliches Repo `vyrex3/PluuuPlayerTizen` an. Im **Default-Branch**, direkt im Root:

```
package.json          TizenBrew-Modul: packageType "app", appName, appPath, keys
icon.png
README.md
config.xml            optional, für das .wgt
app/index.html
app/css/app.css
app/js/*.js
app/img/logo.png
```

`package.json` braucht mindestens:

```json
{
  "name": "pluuuplayer-tizen",
  "version": "0.23.1",
  "packageType": "app",
  "appName": "Pluuu Player",
  "appPath": "app/index.html",
  "keys": ["MediaPlay", "MediaPause", "MediaPlayPause", "MediaStop", "MediaFastForward", "MediaRewind"]
}
```

TizenBrew lädt GitHub-Module über jsDelivr (`cdn.jsdelivr.net/gh/vyrex3/PluuuPlayerTizen/...`). Deshalb muss das Repo öffentlich sein und die Dateien müssen im Root des Default-Branches liegen. Inhalt = dieser Ordner `tizen/`.

## .wgt für Tizen Studio

```bash
bash tizen/scripts/build-wgt.sh
```

Ergebnis: `tizen/dist/PluuuPlayer-0.23.1.wgt`. Das Paket ist unsigniert. In Tizen Studio oder mit der Tizen-CLI signieren und mit dem Device Manager auf den Fernseher spielen. Für die meisten Nutzer ist TizenBrew der einfachere Weg, weil das Samsung-Zertifikat sonst alle paar Monate erneuert werden muss.

## Lokal im Browser prüfen

```bash
cd tizen
python3 -m http.server 8765
```

Dann `http://127.0.0.1:8765/app/index.html` öffnen. Demo-Server: `https://demo.jellyfin.org/stable`, Benutzer `demo`, Passwort leer. Pfeiltasten bewegen den Fokus, Enter ist OK, Rücktaste ist Zurück.

## Was diese Fassung kann

- Serveradresse, Benutzer/Passwort, Quick Connect
- Startseite: Weiterschauen, Als Nächstes, Neu in jeder Videomediathek
- Mediathek: Filme, Serien, Anime (wenn der Name „Anime“ enthält)
- Serie, Staffel, Folge, Suche, Detailseite
- Wiedergabe mit AVPlay, HTML5-Fallback, Direct Play und Transcoding
- Deutsche Tonspur als Standard, Untertitelwahl
- Fortschritt an Jellyfin, Intro/Abspann überspringen, Hinweis auf die nächste Folge
- Fernbedienung: Steuerkreuz, OK, Zurück, Play/Pause, Spulen

## Noch nicht portiert

Tracker (Trakt, Simkl, …), Entdecken-Katalog, Downloads, Live-TV, Watch Party, Musik, die zwölf Designstile außer Cartoon und Dunkel, ASS-Layout, TrueHD/DTS-Durchleitung über AVPlay.
