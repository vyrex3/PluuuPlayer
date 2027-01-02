"""Spielt Seerr, Radarr und Sonarr nach, wahlweise auch Jellyfin. Nur für Prüfungen, alle Daten sind Beispiele."""
import datetime
import json
import re
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TODAY = datetime.date.today()


def movie(id, title, year, age="12", **extra):
    return {"id": id, "mediaType": "movie", "title": title, "originalTitle": title, "releaseDate": f"{year}-03-01", "posterPath": f"/{id}.jpg", "backdropPath": f"/b{id}.jpg", "voteAverage": 7.5, "overview": f"Beschreibung zu {title}.",
            "runtime": 110, "genres": [{"id": 18, "name": "Drama"}], "originalLanguage": "en", "externalIds": {"imdbId": f"tt{id}"}, "credits": {"cast": [{"name": "Mara Lindqvist", "character": "Signe", "profilePath": "/p.jpg"}]},
            "relatedVideos": [{"type": "Trailer", "url": "https://www.youtube.com/watch?v=demo"}], "releases": {"results": [{"iso_3166_1": "DE", "release_dates": [{"certification": age}]}] if age else []}, **extra}


def show(id, tvdb, title, year, seasons, age="16", **extra):
    return {"id": id, "mediaType": "tv", "name": title, "originalName": title, "firstAirDate": f"{year}-04-01", "posterPath": f"/{id}.jpg", "backdropPath": f"/b{id}.jpg", "voteAverage": 8.4, "overview": f"Beschreibung zu {title}.",
            "episodeRunTime": [55], "genres": [{"id": 18, "name": "Drama"}], "originalLanguage": "en", "externalIds": {"tvdbId": tvdb}, "credits": {"cast": []}, "contentRatings": {"results": [{"iso_3166_1": "DE", "rating": age}]},
            "seasons": [{"seasonNumber": number + 1, "episodeCount": count, "name": f"Staffel {number + 1}"} for number, count in enumerate(seasons)], **extra}


ANIME = {"originalLanguage": "ja", "genres": [{"id": 16, "name": "Animation"}]}
MOVIES = [movie(1001, "Nordlicht", 2025), movie(9001, "Sturmwarnung", 2024), movie(9002, "Sturmwarnung", 1998), movie(9003, "Blade Runner 2049", 2017, "16"), movie(9004, "Ohne Freigabe", 2023, None), movie(9005, "Übermorgen", TODAY.year + 1), movie(9006, "Nirgends zu finden", 2020), movie(9007, "Seeungeheuer vs. Kong", 2021), movie(9008, "Kong: Insel", 2017), movie(9009, "Flitzer 3", 2017), movie(9010, "Flitzer", 2006)]
SHOWS = [show(1399, 121361, "Game of Thrones", 2011, [10, 10, 10]), show(31910, 79824, "Naruto Shippuden", 2007, [32], "12", **ANIME), show(46260, 78857, "Naruto", 2002, [57, 43], "12", **ANIME), show(70881, 295685, "Boruto: Naruto Next Generations", 2017, [52], "12", **ANIME)]


def aired(season, episode):
    return (datetime.date(2011, 4, 17) + datetime.timedelta(days=365 * (season - 1) + 7 * (episode - 1))).isoformat()


class World:
    """Was die nachgespielten Dienste gerade wissen."""

    def __init__(self):
        self.log, self.added, self.commands, self.lock = [], {}, {}, threading.Lock()
        self.library = [("Filme", "movies", [{"Id": "m1", "Name": "Nordlicht", "Type": "Movie", "ProviderIds": {"Tmdb": "1001"}}]), ("Serien", "tvshows", []), ("Entdecken – Filme", "movies", [])]
        self.episodes = {}
        self.users = {"token-nela": {"Id": "nela", "Policy": {}}, "token-theo": {"Id": "theo", "Policy": {}}, "token-kind": {"Id": "kind", "Policy": {"MaxParentalRating": 12}}, "token-gesperrt": {"Id": "x", "Policy": {"IsDisabled": True}}}
        self.delivers, self.delay, self.on_search = True, 0.3, None
        self.busy, self.successes = 0, 0

    def count(self, *parts):
        with self.lock:
            return sum(all(part in line for part in parts) for line in self.log)

    def deliver(self, kind, tmdb, season=None, episode=None):
        """Der Abrufdienst hat etwas gefunden und trägt es in Jellyfin ein."""
        if kind == "movie":
            found = next(item for item in MOVIES if item["id"] == tmdb)
            self.library[0][2].append({"Id": f"film-{tmdb}", "Name": found["title"], "Type": "Movie", "ProviderIds": {"Tmdb": str(tmdb)}})
            return
        found = next(item for item in SHOWS if item["id"] == tmdb)
        if not any(item["Id"] == f"serie-{tmdb}" for item in self.library[1][2]):
            self.library[1][2].append({"Id": f"serie-{tmdb}", "Name": found["name"], "Type": "Series", "ProviderIds": {"Tmdb": str(tmdb), "Tvdb": str(found["externalIds"]["tvdbId"])}})
        self.episodes.setdefault(f"serie-{tmdb}", []).append({"Id": f"folge-{tmdb}-{season}-{episode}", "Type": "Episode", "ParentIndexNumber": season, "IndexNumber": episode, "LocationType": "FileSystem"})

    def answer(self, service, method, path, query, body, headers):
        with self.lock:
            self.log.append(f"{service} {method} {path} {json.dumps(query)} {json.dumps(body)}")
        return getattr(self, service)(method, path, query, body, headers)

    def abruf(self, method, path, query, body, headers):
        return (200, {"bereit": True, "katalog": self.successes, "pruefung": self.busy, "status": {"Erfolg": self.successes, "Kein Treffer": 3}}) if path == "/bereit" else (404, {})

    def fetches(self, term):
        """Reagiert auf eine Suche in Jellyfin wie der Abrufdienst: ohne Folge nimmt er die erste, und Folge 1 von Game of Thrones ist überall kaputt."""
        found = re.fullmatch(r"(.+?)(?: \((\d{4})\))?(?: S(\d+)E(\d+))?", term)
        name, year, season, episode = found[1], found[2], int(found[3] or 1), int(found[4] or 1)

        def work():
            time.sleep(self.delay)
            self.busy += 1
            time.sleep(self.delay)
            for kind, item in [("movie", item) for item in MOVIES if not found[3]] + [("tv", item) for item in SHOWS]:
                if (item.get("title") or item.get("name")) == name and (item.get("releaseDate") or item.get("firstAirDate") or "").startswith(year or "") and (item["id"], season, episode) != (1399, 1, 1):
                    self.deliver(kind, item["id"], *((season, episode) if kind == "tv" else ()))
                    self.successes += 1
                    break
            self.busy -= 1
        threading.Thread(target=work, daemon=True).start()

    def jellyfin(self, method, path, query, body, headers):
        match = re.search(r'Token="([^"]+)"', headers.get("Authorization") or "")
        user = self.users.get(match[1] if match else "")
        if not user:
            return 401, {}
        if path == "/Users/Me":
            return 200, user
        if path == "/UserViews":
            return 200, {"Items": [{"Id": f"v{number}", "Name": name, "CollectionType": kind} for number, (name, kind, _) in enumerate(self.library)]}
        if path == "/Items" and "searchTerm" in query:
            if self.on_search:
                self.on_search(query["searchTerm"])
            return 200, {"Items": []}
        if path == "/Items" and "parentId" in query:
            return 200, {"Items": self.library[int(query["parentId"][1:])][2] if query.get("startIndex", "0") == "0" else []}
        if path == "/Items":
            return 200, {"Items": [{"Id": "m1", "ProviderIds": {"Tmdb": "1001"}}] if query.get("includeItemTypes") == "Movie" and query.get("filters") == "IsPlayed" else []}
        if found := re.fullmatch(r"/Shows/([^/]+)/Episodes", path):
            return 200, {"Items": [item for item in self.episodes.get(found[1], []) if str(item["ParentIndexNumber"]) == query.get("season")]}
        return 404, {}

    def seerr(self, method, path, query, body, headers):
        if headers.get("X-Api-Key") != "seerr-schluessel":
            return 403, {}
        path, everything = path.removeprefix("/api/v1"), MOVIES + SHOWS

        def page(items):
            number, size = int(query.get("page", 1)), 4
            return 200, {"page": number, "totalPages": max((len(items) + size - 1) // size, 1), "results": items[(number - 1) * size:number * size]}
        if path == "/search":
            text = query["query"].casefold()
            if text.startswith("tmdb:"):
                return page([item for item in everything if str(item["id"]) == text[5:]])
            if text.startswith("tvdb:"):
                return page([item for item in SHOWS if str(item["externalIds"]["tvdbId"]) == text[5:]])
            return 200, {"page": 1, "totalPages": 1, "results": [item for item in everything if text in (item.get("title") or item["name"]).casefold()] + [{"id": 5, "mediaType": "person", "name": "Jemand"}]}
        if path == "/discover/trending":
            return page(everything)
        if path == "/discover/movies":
            return page([item for item in MOVIES if query.get("language") in (None, item["originalLanguage"])])
        if path == "/discover/tv":
            return page([item for item in SHOWS if query.get("language") in (None, item["originalLanguage"])])
        if found := re.fullmatch(r"/(movie|tv)/(\d+)(/\w+)?(?:/(\d+))?", path):
            item = next((item for item in (MOVIES if found[1] == "movie" else SHOWS) if item["id"] == int(found[2])), None)
            if not item:
                return 404, {}
            if found[3] in ("/recommendations", "/similar"):
                return page([other for other in (MOVIES if found[1] == "movie" else SHOWS) if other is not item])
            if found[3] == "/season":
                count = next((season["episodeCount"] for season in item["seasons"] if season["seasonNumber"] == int(found[4])), 0)
                return 200, {"episodes": [{"episodeNumber": n + 1, "seasonNumber": int(found[4]), "name": f"Folge {n + 1}", "airDate": aired(int(found[4]), n + 1), "stillPath": f"/s{n}.jpg", "overview": "Was bisher geschah.", "voteAverage": 8} for n in range(count)]}
            return 200, item
        return 404, {}

    def arr(self, method, path, body, kind, tmdb_of):
        if path.endswith("/qualityprofile"):
            return 200, [{"id": 4, "name": "Beste"}]
        if path.endswith("/rootfolder"):
            return 200, [{"path": "/medien"}]
        if path.endswith("/queue"):
            return 200, {"records": []}
        if path.endswith("/command") and method == "POST":
            number = len(self.commands) + 1
            self.commands[number] = time.time()
            if self.delivers and (place := tmdb_of(body)):
                threading.Timer(self.delay * 2, self.deliver, (kind, *place)).start()
            return 201, {"id": number, "status": "queued"}
        if found := re.search(r"/command/(\d+)$", path):
            return 200, {"id": int(found[1]), "status": "completed" if time.time() - self.commands[int(found[1])] > self.delay else "started"}
        return None

    def radarr(self, method, path, query, body, headers):
        if headers.get("X-Api-Key") != "radarr-schluessel":
            return 401, {}
        if common := self.arr(method, path, body, "movie", lambda data: next(((tmdb,) for tmdb, id in self.added.items() if data["movieIds"] == [id] and tmdb != 9006), None)):
            return common
        if path == "/api/v3/movie" and method == "GET":
            tmdb = int(query["tmdbId"])
            return 200, [{"id": self.added[tmdb]}] if tmdb in self.added else []
        if path == "/api/v3/movie/lookup/tmdb":
            return 200, {"tmdbId": int(query["tmdbId"]), "title": "Film"}
        if path == "/api/v3/movie":
            self.added[body["tmdbId"]] = 500 + len(self.added)
            return 201, {"id": self.added[body["tmdbId"]]}
        return 404, {}

    def sonarr(self, method, path, query, body, headers):
        if headers.get("X-Api-Key") != "sonarr-schluessel":
            return 401, {}

        def place(data):
            tvdb, season, episode = divmod(data["episodeIds"][0], 100_000)[0], data["episodeIds"][0] % 100_000 // 1000, data["episodeIds"][0] % 1000
            return next(item["id"] for item in SHOWS if item["externalIds"]["tvdbId"] == tvdb), season, episode
        if common := self.arr(method, path, body, "tv", lambda data: None if place(data)[1:] == (1, 1) and place(data)[0] == 1399 else place(data)):
            return common
        if path == "/api/v3/series" and method == "GET":
            tvdb = int(query["tvdbId"])
            return 200, [{"id": tvdb, "tvdbId": tvdb}] if tvdb in self.added or tvdb == 78857 else []
        if path == "/api/v3/series/lookup":
            tvdb = int(query["term"].split(":")[1])
            return 200, [{"tvdbId": tvdb, "title": "Serie", "seasons": [{"seasonNumber": 1, "monitored": True}]}]
        if path == "/api/v3/series":
            self.added[body["tvdbId"]] = body["tvdbId"]
            return 201, {"id": body["tvdbId"], "tvdbId": body["tvdbId"]}
        if path == "/api/v3/episode":
            tvdb, count, found = int(query["seriesId"]), 0, []
            for season in next(item for item in SHOWS if item["externalIds"]["tvdbId"] == tvdb)["seasons"]:
                for number in range(1, season["episodeCount"] + 1):
                    count += 1
                    found.append({"id": tvdb * 100_000 + season["seasonNumber"] * 1000 + number, "seasonNumber": season["seasonNumber"], "episodeNumber": number, "absoluteEpisodeNumber": count, "airDate": aired(season["seasonNumber"], number)})
            return 200, found
        return 404, {}


def start(world, service, port=0):
    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *_):
            pass

        def handle_request(self):
            url = urllib.parse.urlsplit(self.path)
            text = self.rfile.read(int(self.headers.get("Content-Length") or 0))
            status, data = world.answer(service, self.command, url.path, {key: values[0] for key, values in urllib.parse.parse_qs(url.query).items()}, json.loads(text) if text else None, self.headers)
            body = json.dumps(data).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        do_GET = do_POST = do_DELETE = handle_request

    server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    server.daemon_threads = True
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server, f"http://127.0.0.1:{server.server_address[1]}"


def settings(world, **more):
    """Einstellungen für die Erweiterung mit lauter nachgespielten Diensten und kurzen Wartezeiten."""
    return {
        "JELLYFIN_URL": more.pop("jellyfin", None) or start(world, "jellyfin")[1], "SEERR_URL": start(world, "seerr")[1], "SEERR_KEY": "seerr-schluessel",
        "RADARR_URL": start(world, "radarr")[1], "RADARR_KEY": "radarr-schluessel", "SONARR_URL": start(world, "sonarr")[1], "SONARR_KEY": "sonarr-schluessel", "PORT": "0",
        "SUCHE_TAKT_SEKUNDEN": "0.1", "BIBLIOTHEK_WARTEN_SEKUNDEN": "0.2", "SUCHE_NACHLAUF_SEKUNDEN": "0.6", "SUCHE_HOECHSTENS_SEKUNDEN": "8", **more,
    }
