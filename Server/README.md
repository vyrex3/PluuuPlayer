# Pluuu Entdecken: Servererweiterung

Gehört zum Schalter „Erweiterte Suche & Entdecken“ im Pluuu Player. Sie zeigt der App Filme, Serien und Anime, die noch nicht in Jellyfin stehen, und stößt beim Abspielen die Suche nach einer Quelle an.
Eine Datei, nur Python ab 3.10, keine weiteren Pakete. Benutze sie nur mit Quellen, die du nutzen darfst.

## Was sie tut und was nicht

- Jede Anfrage braucht eine gültige Anmeldung bei Jellyfin. Sie fragt dort nach, wem das Token gehört, und beachtet Sperren und Altersfreigaben. Administratorrechte braucht niemand.
- Metadaten kommen aus Seerr. Die Schlüssel für Seerr, Radarr und Sonarr bleiben auf dem Server.
- Sie sucht selbst keine Dateien und prüft weder Ton noch Laufzeit oder Qualität. Das bleibt beim vorhandenen Abrufdienst.
- Ins Protokoll kommen nur Arten von Fehlern, nie Titel, Tokens oder Adressen.

## Ablauf beim Abspielen

1. Steht der Titel schon in Jellyfin, kommt sofort seine Kennung zurück. Geprüfte Mediatheken gehen vor „Entdecken“.
2. Sonst sucht sie einmal in Jellyfin mit `SearchTerm`. Daran erkennt der vorhandene Abrufdienst den Wunsch. Danach wartet sie bis zu 45 Sekunden auf den Eintrag.
3. Kommt nichts und sind Radarr und Sonarr eingetragen, sucht sie dort genau diesen Film oder diese eine Folge. Fehlt der Titel, trägt sie ihn unbeobachtet ein.
4. Sobald der Abrufdienst den Titel in Jellyfin eingetragen hat, bekommt die App seine Kennung und spielt ihn ab.

Mehrere Klicks und mehrere Benutzer teilen sich eine Suche. Nach einem Misserfolg wird eine Stunde lang nicht neu gesucht.

**Mit einem Abrufdienst (`ABRUF_URL`)** entfallen die Schritte 2 und 3: Die Erweiterung sucht in Jellyfin genau nach „Titel (Jahr) S02E05“, der Dienst davor reagiert darauf, prüft die Quellen selbst und trägt den Titel
ein. Unter `/bereit` steht, ob er noch prüft. Ist er nach der Prüfung eine gute halbe Minute untätig (oder fängt 75 Sekunden lang gar nicht erst an) und nichts da, gibt es gerade keine Quelle. Er prüft einen Titel nach dem anderen, und nach einem Misserfolg sucht er selbst erst nach einer
Stunde, einem Tag und einer Woche wieder. `einrichten.py` findet ihn von selbst.

## Installieren (Ubuntu)

Auf dem Server, die Schlüssel fragt das Programm verdeckt ab und prüft sie sofort:

```bash
sudo python3 einrichten.py
```

Noch einmal starten schadet nicht, `sudo python3 einrichten.py --entfernen` nimmt alles wieder zurück. Geprüft auf Ubuntu 24.04 mit `test_einrichten.py` (Ablauf „Server“). Wer es lieber von Hand macht:

```bash
sudo mkdir -p /opt/pluuu-entdecken
sudo cp pluuu_entdecken.py /opt/pluuu-entdecken/
sudo install -m 600 entdecken.env.beispiel /etc/pluuu-entdecken.env
sudo nano /etc/pluuu-entdecken.env
sudo cp pluuu-entdecken.service /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now pluuu-entdecken
systemctl status pluuu-entdecken
```

Der Dienst hört nur auf `127.0.0.1`. Tailscale macht ihn mit gültigem Zertifikat erreichbar, nur im eigenen Tailnet:

```bash
sudo tailscale serve --bg --https=8790 http://127.0.0.1:8790
```

Die App findet ihn von selbst unter demselben Namen wie Jellyfin und Anschluss 8790. Probe ohne Anmeldung, richtig ist `{"code": "login"}`:

```bash
curl https://DEIN-SERVER:8790/api/v1/capabilities
```

In Seerr sollte bei dem Konto, zu dem der Schlüssel gehört, Deutsch als Sprache eingestellt sein. Sonst stehen manche Titel in den Reihen auf Englisch.

## Wieder entfernen

```bash
sudo tailscale serve --https=8790 off
sudo systemctl disable --now pluuu-entdecken
sudo rm -r /opt/pluuu-entdecken /etc/pluuu-entdecken.env /etc/systemd/system/pluuu-entdecken.service
```

## Schnittstelle

Anmeldung bei allen Wegen: `Authorization: MediaBrowser Token="…"`, dasselbe Token wie bei Jellyfin. Antworten sind JSON.

| Weg | Antwort |
| --- | --- |
| `GET /api/v1/capabilities` | `name`, `version`, `canSearchMovies`, `canSearchSeries` |
| `GET /api/v1/discover` | `rows` mit `id`, `title`, `type` |
| `GET /api/v1/discover/{id}?page=1` | `items`, `hasMore` |
| `GET /api/v1/search?query=…&page=1` | `items`, `hasMore`, `episode` (`season`, `episode`), wenn die Eingabe eine Folge nennt |
| `GET /api/v1/movie/{tmdbId}`, `GET /api/v1/tv/{tmdbId}` | ein Titel mit `cast`, `trailer`, `similar`, `genres`, `runtime`, `age`, `seasons` |
| `GET /api/v1/tv/{tmdbId}/season/{n}` | `episodes` |
| `POST /api/v1/resolve` | `{"type":"movie"\|"tv","tmdbId":1,"tvdbId":1,"season":1,"episode":1}` → `status`, `requestId`, `itemId` |
| `GET /api/v1/resolve/{requestId}` | derselbe Stand, `retryAfter` nennt die Pause bis zur nächsten Frage |
| `DELETE /api/v1/resolve/{requestId}` | Auftrag dieses Benutzers beenden |

Ein Titel hat `type`, `tmdbId`, `title`, `originalTitle`, `year`, `poster`, `backdrop`, `overview`, `rating`, `isAnime`, `library` (`checked`, `unchecked` oder `null`) und `itemId`.
`status` ist `queued`, `searching`, `checking`, `ready` oder `failed`. Fehler tragen `code`: `login`, `forbidden`, `unknown`, `invalid`, `limit`, `noSource`, `notAired`, `mapping`, `unavailable`, `timeout`,
`setup`, `upstream`, `error`. Bei `limit` steht die Wartezeit auch in `Retry-After`.

## Prüfen

```bash
python3 -m unittest test_entdecken
```

`simulation.py` spielt Jellyfin, Seerr, Radarr und Sonarr nach. Gegen echte Dienste ist die Erweiterung noch nicht gelaufen.
