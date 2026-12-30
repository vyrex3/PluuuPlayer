"""Spielt Seerr, Radarr und Sonarr für Prüfungen nach, mit denselben erfundenen Titeln wie demo_tracker.py.

demo_server.py startet alle drei mit --wuensche: Seerr auf 5055, Radarr auf 7878, Sonarr auf 8989. Der Schlüssel heißt überall "demo-key".
Ein Wunsch wartet kurz auf Freigabe, wird dann gesucht und lädt in etwa einer Minute. Unter /anfragen steht, was die App bestellt hat.
"""
import json
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

KEY = "demo-key"
SESSION = "connect.sid=s%3Ademo"
APPROVED = set()
CODES = {}
WANTED = []
# (Art, Nummer bei TMDB): Zeitpunkt des Wunsches, Nummer, Staffeln
REQUESTS = {}
RADARR = {}
# Nummer: {Staffel: 0, wenn sie da ist, sonst Zeitpunkt des Wunsches}. Nicht überwachte Staffeln fehlen darin.
SONARR = {}
MOVIES, SHOWS = [], []
# Kennt nur Sonarr, und nur mit der Nummer bei TheTVDB.
ANIME = (2101, "Klingen im Nebel", 2025, 8.7, "Im Nebel verliert jedes Schwert seinen Besitzer.")


def load(tracker):
    MOVIES.extend((1000 + row[0], *row[1:4], row[6]) for row in tracker.MOVIES)
    SHOWS.extend((2000 + row[0], *row[1:4], row[6]) for row in tracker.SHOWS)
    now = time.time()
    REQUESTS[("movie", 1008)] = (now - 60, 1, None)
    REQUESTS[("tv", 2003)] = (now + 3600, 2, [1])
    # Auf dem Beispielserver liegen Nordlicht, Salzwind, Neonregen und Kometenjahr, dazu Hafenviertel zum Teil.
    RADARR.update({1001: 0, 1002: 0, 1003: 0})
    SONARR.update({2001: {1: 0}, 2002: {1: 0, 2: 0, 3: 0}, 2004: {1: now - 60}})


def progress(since):
    """Wie weit ein Wunsch ist: None wartet oder sucht, sonst 0 bis 1."""
    age = time.time() - since - 12
    return None if age < 0 else min(age / 200, 0.99)


def media(kind, number):
    if (kind, number) in (("movie", 1001), ("movie", 1002), ("movie", 1003), ("movie", 1007), ("tv", 2002)):
        return {"tmdbId": number, "mediaType": kind, "status": 5}
    entry = REQUESTS.get((kind, number))
    if kind == "tv" and number == 2001:
        info = {"tmdbId": number, "mediaType": kind, "status": 4, "seasons": [{"seasonNumber": 1, "status": 5}, {"seasonNumber": 2, "status": 1}]}
    elif not entry:
        return None
    else:
        info = {"tmdbId": number, "mediaType": kind, "status": 2 if time.time() - entry[0] < 5 else 3}
    if entry:
        done = progress(entry[0])
        info["requests"] = [request(kind, number, False)]
        if done is not None and kind == "movie":
            info["downloadStatus"] = [{"size": 8000000000, "sizeLeft": int(8000000000 * (1 - done)), "timeLeft": f"00:{int(20 * (1 - done)):02}:30", "status": "downloading", "title": "demo"}]
    return info


def request(kind, number, with_media=True):
    since, id, seasons = REQUESTS[(kind, number)]
    found = {"id": id, "type": kind, "status": 1 if time.time() - since < 5 else 2, "requestedBy": {"id": 1, "displayName": "Demo"}, "seasons": [{"seasonNumber": season, "status": 2} for season in seasons or []]}
    return found | {"media": {key: value for key, value in media(kind, number).items() if key != "requests"}} if with_media else found


def result(kind, row, details=False):
    number, title, year, rating, text = row
    found = {"id": number, "overview": text, "voteAverage": rating, "posterPath": f"/{kind}{number}.jpg", "backdropPath": f"/{kind}{number}b.jpg", "mediaInfo": media(kind, number)}
    found |= {"title": title, "originalTitle": title, "releaseDate": f"{year}-03-14"} if kind == "movie" else {"name": title, "originalName": title, "firstAirDate": f"{year}-03-14"}
    if not details:
        return found | {"mediaType": kind}
    return found | ({} if kind == "movie" else {"seasons": [{"seasonNumber": season, "episodeCount": 8, "name": f"Staffel {season}"} for season in range(4)]})


def movie(row, queue=False):
    number, title, year, rating, text = row
    poster = f"https://image.tmdb.org/t/p/original/movie{number}.jpg"
    return {"id": number if number in RADARR else 0, "tmdbId": number, "title": title, "originalTitle": title, "year": year, "overview": text, "titleSlug": str(number), "hasFile": RADARR.get(number) == 0,
            "remotePoster": poster, "images": [{"coverType": "poster", "remoteUrl": poster}], "ratings": {"tmdb": {"value": rating}}}


def series(row):
    number, title, year, rating, text = row
    poster = f"https://image.tmdb.org/t/p/original/tv{number}.jpg"
    known = SONARR.get(number)
    seasons = [{"seasonNumber": season, "monitored": season > 0 if known is None else season in known} for season in range(4)]
    if known is not None:
        for season in seasons:
            season["statistics"] = {"episodeFileCount": 8 if known.get(season["seasonNumber"]) == 0 else 0, "totalEpisodeCount": 8}
    return {"title": title, "tvdbId": number + 5000, "tmdbId": 0 if row is ANIME else number, "year": year, "overview": text, "monitored": True, "genres": ["Anime" if row is ANIME else "Drama"], "seasons": seasons,
            "remotePoster": poster, "images": [{"coverType": "poster", "remoteUrl": poster}], "ratings": {"votes": 10, "value": rating}} | ({} if known is None else {"id": number, "path": f"/serien/{title}"})


class Base(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def reply(self, value, status=200, cookie=None):
        data = json.dumps(value, ensure_ascii=False).encode() if status != 204 else b""
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        if cookie:
            self.send_header("Set-Cookie", cookie + "; Path=/; HttpOnly")
        self.end_headers()
        self.wfile.write(data)

    def body(self):
        length = int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(length) or "{}") if length else {}

    def do_GET(self):
        self.answer("GET")

    def do_POST(self):
        self.answer("POST")

    def do_PUT(self):
        self.answer("PUT")

    def do_DELETE(self):
        self.answer("DELETE")

    def answer(self, method):
        url = urlparse(self.path)
        data = self.body()
        if url.path == "/anfragen":
            return self.reply(WANTED)
        self.handle_path(method, url.path.replace("/api/v1", "", 1).replace("/api/v3", "", 1), {key: value[0] for key, value in parse_qs(url.query).items()}, data)


class Seerr(Base):
    def handle_path(self, method, path, query, data):
        if path == "/settings/public":
            return self.reply({"initialized": True, "mediaServerType": 2, "applicationTitle": "Seerr"})
        if path == "/auth/jellyfin/quickconnect/initiate":
            CODES["geheim"] = "731904"
            return self.reply({"code": "731904", "secret": "geheim"})
        if path == "/auth/jellyfin/quickconnect/authenticate":
            return self.reply({"id": 1, "displayName": "Demo"}, cookie=SESSION) if CODES.get(data.get("secret")) in APPROVED else self.reply({"message": "Quick Connect not authorized."}, 403)
        if self.headers.get("X-Api-Key") != KEY and SESSION not in (self.headers.get("Cookie") or ""):
            return self.reply({"status": 403, "error": "You do not have permission to access this endpoint"}, 403)
        if path == "/auth/me":
            return self.reply({"id": 1, "displayName": "Demo", "permissions": 2})
        lists = {"/discover/trending": [("movie", MOVIES[3]), ("tv", SHOWS[3]), ("movie", MOVIES[4]), ("tv", SHOWS[0]), ("movie", MOVIES[5]), ("tv", SHOWS[5])],
                 "/discover/movies": [("movie", row) for row in MOVIES], "/discover/tv": [("tv", row) for row in SHOWS], "/discover/movies/upcoming": [("movie", row) for row in MOVIES if row[2] == 2026]}
        if path in lists:
            return self.reply({"page": 1, "totalPages": 1, "results": [result(*entry) for entry in lists[path]]})
        if path == "/search":
            wanted = query.get("query", "").lower()
            return self.reply({"page": 1, "totalPages": 1, "results": [result(kind, row) for kind, rows in (("movie", MOVIES), ("tv", SHOWS)) for row in rows if wanted in row[1].lower()]
                               + [{"id": 9, "mediaType": "person", "name": "Niemand"}]})
        if path == "/request" and method == "GET":
            return self.reply({"pageInfo": {}, "results": [request(*key) for key in sorted(REQUESTS, key=lambda key: -REQUESTS[key][1])]})
        if path == "/request" and method == "POST":
            WANTED.append({"Dienst": "Seerr", **data})
            key = (data["mediaType"], data["mediaId"])
            if key in REQUESTS:
                return self.reply({"message": "Request for this media already exists."}, 409)
            seasons = data.get("seasons")
            REQUESTS[key] = (time.time(), len(WANTED) + 10, ([1, 2, 3] if key[1] != 2001 else [2, 3]) if seasons == "all" else seasons)
            return self.reply(request(*key), 201)
        parts = path.strip("/").split("/")
        if parts[0] == "request" and method == "DELETE":
            for key in [key for key, entry in REQUESTS.items() if entry[1] == int(parts[1])]:
                del REQUESTS[key]
            return self.reply({}, 204)
        if parts[0] in ("movie", "tv") and len(parts) == 2:
            for row in MOVIES if parts[0] == "movie" else SHOWS:
                if str(row[0]) == parts[1]:
                    return self.reply(result(parts[0], row, details=True))
        self.reply({"message": "Not found"}, 404)


class Radarr(Base):
    def handle_path(self, method, path, query, data):
        if path == "/ping":
            return self.reply({"status": "OK"})
        if self.headers.get("X-Api-Key") != KEY:
            return self.reply({"error": "Unauthorized"}, 401)
        if path == "/system/status":
            return self.reply({"appName": "Radarr", "version": "6.0.4"})
        if path == "/qualityprofile":
            return self.reply([{"id": 1, "name": "HD-1080p"}, {"id": 4, "name": "Ultra-HD"}])
        if path == "/rootfolder":
            return self.reply([{"id": 1, "path": "/filme", "freeSpace": 812000000000}, {"id": 2, "path": "/kinder", "freeSpace": 96000000000}])
        if path == "/movie/lookup":
            return self.reply([movie(row) for row in MOVIES if query.get("term", "").lower() in row[1].lower()])
        if path == "/movie/lookup/tmdb" or path == "/movie" and method == "GET":
            found = [movie(row) for row in MOVIES if str(row[0]) == query.get("tmdbId")]
            if path == "/movie":
                return self.reply([entry for entry in found if entry["id"]])
            return self.reply(found[0]) if found else self.reply({"message": "NotFound"}, 404)
        if path == "/movie" and method == "POST":
            WANTED.append({"Dienst": "Radarr", **{key: data.get(key) for key in ("tmdbId", "qualityProfileId", "rootFolderPath", "monitored", "addOptions")}})
            RADARR[data["tmdbId"]] = time.time()
            return self.reply(data, 201)
        if path == "/queue":
            records = []
            for row in MOVIES:
                since = RADARR.get(row[0]) or (REQUESTS.get(("movie", row[0])) or [0])[0]
                done = progress(since) if since else None
                if done is not None:
                    records.append({"size": 8000000000, "sizeleft": int(8000000000 * (1 - done)), "timeleft": f"00:{int(20 * (1 - done)):02}:30", "status": "downloading", "trackedDownloadStatus": "ok", "movie": movie(row)})
            return self.reply({"page": 1, "totalRecords": len(records), "records": records})
        self.reply({"message": "NotFound"}, 404)


class Sonarr(Base):
    def handle_path(self, method, path, query, data):
        rows = SHOWS + [ANIME]
        if path == "/ping":
            return self.reply({"status": "OK"})
        if self.headers.get("X-Api-Key") != KEY:
            return self.reply({"error": "Unauthorized"}, 401)
        if path == "/system/status":
            return self.reply({"appName": "Sonarr", "version": "4.0.20"})
        if path == "/qualityprofile":
            return self.reply([{"id": 1, "name": "HD-1080p"}, {"id": 6, "name": "WEB 2160p"}])
        if path == "/rootfolder":
            return self.reply([{"id": 1, "path": "/anime", "freeSpace": 340000000000}, {"id": 2, "path": "/serien", "freeSpace": 512000000000}])
        if path == "/series/lookup":
            kind, _, number = query.get("term", "").partition(":")
            if kind in ("tmdb", "tvdb"):
                return self.reply([series(row) for row in rows if row is not ANIME and str(row[0]) == number and kind == "tmdb" or str(row[0] + 5000) == number and kind == "tvdb"])
            return self.reply([series(row) | {"statistics": {}} for row in rows if query.get("term", "").lower() in row[1].lower()])
        if path == "/series" and method == "GET":
            return self.reply([series(row) for row in rows if str(row[0] + 5000) == query.get("tvdbId") and row[0] in SONARR])
        if path.startswith("/series/") and method == "GET":
            return self.reply(next(series(row) for row in rows if path == f"/series/{row[0]}"))
        if path == "/series" or path.startswith("/series/"):
            number, monitored = data["tvdbId"] - 5000, [season["seasonNumber"] for season in data["seasons"] if season["monitored"]]
            WANTED.append({"Dienst": "Sonarr", "Staffeln": monitored, **{key: data.get(key) for key in ("tvdbId", "qualityProfileId", "rootFolderPath", "seriesType", "monitorNewItems", "addOptions")}})
            SONARR[number] = {season: SONARR.get(number, {}).get(season, time.time()) for season in monitored}
            return self.reply(data, 201 if method == "POST" else 202)
        if path == "/episode":
            return self.reply([])
        if path == "/command":
            WANTED.append({"Dienst": "Sonarr", **data})
            return self.reply({"id": 1}, 201)
        if path == "/queue":
            records = []
            for row in rows:
                for season, since in SONARR.get(row[0], {}).items():
                    done = progress(since) if since else None
                    if done is not None:
                        # Eine ganze Staffel steht einmal je Folge da.
                        records += [{"id": row[0] * 100 + number, "downloadId": f"{row[0]}-{season}", "seasonNumber": season, "size": 24000000000, "sizeleft": int(24000000000 * (1 - done)), "timeleft": f"00:{int(40 * (1 - done)):02}:30",
                                     "status": "downloading", "trackedDownloadStatus": "ok", "series": series(row)} for number in range(8)]
            return self.reply({"page": 1, "totalRecords": len(records), "records": records})
        self.reply({"message": "NotFound"}, 404)


def start(tracker, seerr=5055, radarr=7878, sonarr=8989):
    load(tracker)
    for port, handler in ((seerr, Seerr), (radarr, Radarr), (sonarr, Sonarr)):
        threading.Thread(target=ThreadingHTTPServer(("127.0.0.1", port), handler).serve_forever, daemon=True).start()
