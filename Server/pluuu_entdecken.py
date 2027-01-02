#!/usr/bin/env python3
"""Pluuu Entdecken: Servererweiterung für „Erweiterte Suche & Entdecken“ im Pluuu Player.

Verbindet eine Jellyfin-Anmeldung mit dem Katalog von Seerr und stößt beim Abspielen eine Quellensuche an. Braucht nur Python ab 3.10, keine weiteren Pakete.
Schlüssel für Seerr, Radarr und Sonarr bleiben hier. Der Dienst sucht selbst keine Dateien, das machen Jellyfin, Radarr und Sonarr mit dem vorhandenen Abrufdienst.
"""
import datetime
import difflib
import hashlib
import json
import os
import re
import secrets
import threading
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

VERSION = 1
PICTURES = "https://image.tmdb.org/t/p/"


class Problem(Exception):
    """Fehler, den die App versteht. `code` ist fest, den Text dazu schreibt die App."""

    def __init__(self, status, code, retry=None):
        super().__init__(code)
        self.status, self.code, self.retry = status, code, retry


# Titel

def words(text):
    text = unicodedata.normalize("NFKD", unicodedata.normalize("NFKC", text or "").casefold())
    text = "".join(letter for letter in text if not unicodedata.combining(letter) and letter not in "'’‘`´")
    return "".join(letter if letter.isalnum() else " " for letter in text).split()


def plain(text):
    return " ".join(words(text))


def parse(query):
    """Zerlegt eine Eingabe in Titel, Jahr, Kennung und Folge."""
    query = (query or "").strip()
    found = {"title": query, "year": None, "tmdb": None, "tvdb": None, "season": None, "episode": None, "absolute": None, "whole": None}
    if match := re.fullmatch(r"(tmdb|tvdb)\s*[:# ]\s*(\d{1,9})", query, re.I):
        found[match[1].lower()] = int(match[2])
        return found
    text = plain(query)
    for pattern in (r"(.+?) s0*(\d{1,2}) ?e0*(\d{1,4})", r"(.+?) 0*(\d{1,2})x0*(\d{1,4})", r"(.+?) (?:staffel|season) 0*(\d{1,2}) (?:folge|episode|ep) 0*(\d{1,4})"):
        if (match := re.fullmatch(pattern, text)) and int(match[3]):
            found.update(title=match[1], season=int(match[2]), episode=int(match[3]))
            break
    else:
        # „Blade Runner 2049“ ist ein Titel. Eine Zahl allein zählt nur bis drei Stellen als Folge.
        for pattern in (r"(.+?) (?:folge|episode|ep) 0*(\d{1,4})", r"(.+?) 0*(\d{1,3})"):
            if (match := re.fullmatch(pattern, text)) and int(match[2]):
                found.update(title=match[1], absolute=int(match[2]))
                if not re.search(r" (?:folge|episode|ep) \d+$", text):
                    # „Cars 3“ oder „Naruto 27“? Das zeigt erst die Suche.
                    found["whole"] = query
                break
    if match := re.fullmatch(r"(.+?)\s*[( ]((?:19|20)\d\d)\)?", found["title"]):
        found.update(title=match[1].strip(), year=int(match[2]))
    return found


def rank(item, title, year):
    """Genau gleich vor Anfang vor Rest. So steht „Naruto“ vor „Naruto Shippuden“."""
    names = [plain(name) for name in (item["title"], item.get("originalTitle")) if name]
    wanted = plain(title)
    place = 0 if wanted in names else 1 if any(name.startswith(wanted + " ") for name in names) else 2 if any(wanted in name for name in names) else 3
    return (place, 0 if not year or item.get("year") == year else 1)


def closeness(item, title):
    """Wie ähnlich ein Titel der Eingabe ist, von 0 bis 1. Für Tippfehler: „gozilla vs kong“ meint „Godzilla vs. Kong“."""
    wanted, best = words(title), 0
    for name in (item["title"], item.get("originalTitle")):
        have = words(name)
        if not have or not wanted:
            continue
        whole = difflib.SequenceMatcher(None, " ".join(wanted), " ".join(have)).ratio()
        # Jedes Wort der Eingabe muss ungefähr im Titel stehen, sonst passt „King Kong“ auch zu „Hong Kong“.
        every = all(any(word == other or len(word) > 3 and difflib.SequenceMatcher(None, word, other).ratio() >= 0.75 for other in have) for word in wanted)
        best = max(best, whole if every or whole >= 0.85 else 0)
    return best


def year_of(date):
    return int(date[:4]) if date and re.match(r"\d{4}", date) else None


# Verbindungen nach innen

class Service:
    """Ein Dienst auf diesem Server. Folgt keiner Weiterleitung, damit Schlüssel und Tokens nie woanders landen."""

    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, *_):
            return None

    opener = urllib.request.build_opener(NoRedirect)

    def __init__(self, address, headers=None):
        self.address, self.headers = address.rstrip("/"), headers or {}

    def send(self, method, path, query=None, body=None, headers=None, timeout=25):
        pairs = [(key, value) for key, value in (query or {}).items() if value is not None]
        # Seerr versteht „+“ nicht als Leerzeichen.
        url = self.address + path + ("?" + urllib.parse.urlencode(pairs, quote_via=urllib.parse.quote) if pairs else "")
        data = None if body is None else json.dumps(body).encode()
        request = urllib.request.Request(url, data, {"Accept": "application/json", **self.headers, **(headers or {}), **({"Content-Type": "application/json"} if data else {})}, method=method)
        try:
            with self.opener.open(request, timeout=timeout) as response:
                text = response.read(20_000_000)
                return json.loads(text) if text.strip() else None
        except urllib.error.HTTPError as error:
            wait = error.headers.get("Retry-After") if error.headers else None
            error.close()
            if error.code == 429:
                raise Problem(429, "limit", int(wait) if wait and wait.isdigit() else 60) from None
            raise Problem(error.code, "upstream") from None
        except (OSError, ValueError):
            raise Problem(502, "upstream") from None

    def get(self, path, query=None, **options):
        return self.send("GET", path, query, **options)


class Cache:
    def __init__(self, size=3000):
        self.size, self.entries, self.lock = size, {}, threading.Lock()

    def get(self, key, seconds, load):
        now = time.monotonic()
        with self.lock:
            entry = self.entries.get(key)
        if entry and entry[0] > now:
            return entry[1]
        value = load()
        with self.lock:
            if len(self.entries) >= self.size:
                for old in sorted(self.entries, key=lambda name: self.entries[name][0])[: self.size // 4]:
                    del self.entries[old]
            self.entries[key] = (now + seconds, value)
        return value

    def drop(self, key):
        with self.lock:
            self.entries.pop(key, None)


# Jellyfin

class User:
    def __init__(self, id, token, limit, blocks_unrated):
        self.id, self.token, self.limit, self.blocks_unrated = id, token, limit, blocks_unrated


class Jellyfin:
    def __init__(self, settings):
        self.service = Service(settings["JELLYFIN_URL"])
        self.discover = settings.get("ENTDECKEN_BIBLIOTHEKEN", "Entdecken")
        self.cache = Cache(200)
        self.titles = {}

    @staticmethod
    def header(token):
        return {"Authorization": f'MediaBrowser Client="Pluuu Entdecken", Device="Server", DeviceId="pluuu-entdecken", Version="{VERSION}", Token="{token}"'}

    def get(self, user, path, query=None, **options):
        return self.service.get(path, {"userId": user.id, **(query or {})}, headers=self.header(user.token), **options)

    def user(self, token):
        """Fragt Jellyfin, wem das Token gehört. Eine Minute gemerkt, unter einer Prüfsumme statt dem Token selbst."""
        if not re.fullmatch(r"[A-Za-z0-9_\-]{1,200}", token or ""):
            raise Problem(401, "login")

        def load():
            try:
                data = self.service.get("/Users/Me", headers=self.header(token))
            except Problem as problem:
                raise Problem(401, "login") if problem.status in (400, 401, 403) else problem
            policy = data.get("Policy") or {}
            if policy.get("IsDisabled") or policy.get("EnableMediaPlayback") is False:
                raise Problem(403, "forbidden")
            return User(data["Id"], token, policy.get("MaxParentalRating"), bool({"Movie", "Series"} & set(policy.get("BlockUnratedItems") or [])))
        return self.cache.get("user" + hashlib.sha256(token.encode()).hexdigest(), 60, load)

    def index(self, user, is_fresh=False):
        """Alle Filme und Serien, die dieser Benutzer sieht, nach ihren Kennungen. Kommt ohne Suchbegriff aus und löst deshalb auf dem Server nichts aus."""
        key = "index" + user.id
        if is_fresh:
            self.cache.drop(key)

        def load():
            found, titles = {}, set()
            for view in (self.get(user, "/UserViews") or {}).get("Items", []):
                if view.get("CollectionType") not in (None, "", "movies", "tvshows", "mixed", "unknown"):
                    continue
                # Titel aus „Entdecken“ sind Vorschläge, geprüft sind sie erst in den anderen Mediatheken.
                is_checked = not (self.discover and plain(view.get("Name")).startswith(plain(self.discover)))
                start = 0
                while True:
                    items = (self.get(user, "/Items", {
                        "parentId": view["Id"], "recursive": "true", "includeItemTypes": "Movie,Series", "fields": "ProviderIds", "enableUserData": "false", "enableImages": "false",
                        "enableTotalRecordCount": "false", "sortBy": "SortName", "startIndex": start, "limit": 1000}) or {}).get("Items", [])
                    for item in items:
                        kind = "movie" if item.get("Type") == "Movie" else "tv"
                        titles.add(item.get("Name") or "")
                        for name, value in (item.get("ProviderIds") or {}).items():
                            place = (kind, name.lower(), str(value))
                            if place not in found or is_checked and not found[place][1]:
                                found[place] = (item["Id"], is_checked)
                    start += len(items)
                    if len(items) < 1000 or start >= 50_000:
                        break
            self.titles[user.id] = titles
            return found
        return self.cache.get(key, 60, load)

    def names(self, user):
        """Alle Titel, die dieser Benutzer sieht. Hilft beim Verbessern von Tippfehlern."""
        self.index(user)
        return self.titles.get(user.id, ())

    def find(self, user, wanted, is_fresh=False):
        """(Kennung in Jellyfin, schon geprüft?) oder None. Bei Serien die eine Folge, ohne Folge die Serie selbst."""
        index = self.index(user, is_fresh)
        hits = [index.get((wanted["type"], name, str(wanted[key]))) for name, key in (("tmdb", "tmdbId"), ("tvdb", "tvdbId")) if wanted.get(key)]
        hits = sorted((hit for hit in hits if hit), key=lambda hit: not hit[1])
        if not hits or wanted["type"] == "movie" or not wanted.get("episode"):
            return hits[0] if hits else None
        for series, is_checked in hits:
            # Sonarr zählt manchmal anders als TMDB, und Jellyfin übernimmt die Zählung von dort.
            season, episode = wanted.get("place") or (wanted["season"], wanted["episode"])
            page = self.get(user, f"/Shows/{series}/Episodes", {"season": season}) or {}
            for item in page.get("Items", []):
                if item.get("IndexNumber") == episode and item.get("ParentIndexNumber") == season and item.get("LocationType") != "Virtual":
                    return item["Id"], is_checked
        return None

    def ask_for(self, user, title):
        """Eine gewöhnliche Suche mit SearchTerm. Daran erkennt der vorhandene Abrufdienst, dass jemand diesen Titel möchte."""
        self.get(user, "/Items", {"recursive": "true", "searchTerm": title, "includeItemTypes": "Movie,Series", "limit": 20}, timeout=60)

    def liked(self, user):
        """Was der Benutzer zuletzt gesehen oder mit einem Herz markiert hat, als Kennungen bei TMDB."""
        def load():
            found = []
            for kind, filters in (("Movie", "IsPlayed"), ("Series", "IsPlayed"), ("Movie", "IsFavorite"), ("Series", "IsFavorite")):
                page = self.get(user, "/Items", {"recursive": "true", "includeItemTypes": kind, "filters": filters, "fields": "ProviderIds", "sortBy": "DatePlayed", "sortOrder": "Descending", "limit": 6}) or {}
                for item in page.get("Items", []):
                    if (id := (item.get("ProviderIds") or {}).get("Tmdb")) and str(id).isdigit():
                        found.append(("movie" if kind == "Movie" else "tv", int(id)))
            return list(dict.fromkeys(found))
        return self.cache.get("liked" + user.id, 600, load)


# Katalog

def picture(path, size):
    return f"{PICTURES}{size}{path}" if path and path.startswith("/") else None


class Catalog:
    """Metadaten über Seerr."""

    # Name der Reihe, Weg, feste Angaben. Weggelassen wird, was gerade leer ist.
    ROWS = {
        "beliebt": ("Aktuell beliebt", None), "neue-filme": ("Neue Filme", "movie"), "filme": ("Beliebte Filme", "movie"), "serien": ("Beliebte Serien", "tv"), "neue-serien": ("Neue Serien", "tv"),
        "deutsche-filme": ("Deutsche Filme", "movie"), "deutsche-serien": ("Deutsche Serien", "tv"), "anime": ("Anime", "tv"), "top": ("Top-Bewertungen", "movie"),
        "film-tipps": ("Filmempfehlungen", "movie"), "serien-tipps": ("Serienempfehlungen", "tv"), "fuer-dich": ("Für dich", None),
    }

    def __init__(self, settings):
        self.service = Service(settings["SEERR_URL"], {"X-Api-Key": settings["SEERR_KEY"]})
        self.cache = Cache()
        self.workers = ThreadPoolExecutor(8)

    def get(self, path, query=None, seconds=3600):
        query = query or {}
        return self.cache.get(path + json.dumps(query, sort_keys=True), seconds, lambda: self.service.get("/api/v1" + path, query))

    @staticmethod
    def item(data, kind=None):
        kind = data.get("mediaType") or kind
        title = data.get("title") if kind == "movie" else data.get("name") if kind == "tv" else None
        if not title or not data.get("id") or data.get("adult"):
            return None
        date = data.get("releaseDate" if kind == "movie" else "firstAirDate")
        return {
            "type": kind, "tmdbId": data["id"], "title": title, "originalTitle": data.get("originalTitle" if kind == "movie" else "originalName"), "year": year_of(date), "date": date or None,
            "poster": picture(data.get("posterPath"), "w500"), "backdrop": picture(data.get("backdropPath"), "w1280"), "overview": data.get("overview") or None,
            "rating": round(data["voteAverage"], 1) if data.get("voteAverage") else None,
            "isAnime": data.get("originalLanguage") == "ja" and 16 in (data.get("genreIds") or [genre.get("id") for genre in data.get("genres") or []]),
        }

    def page(self, path, page, kind=None, **query):
        data = self.get(path, {"page": page, "language": "de", **query}) or {}
        items = [item for item in (self.item(entry, kind) for entry in data.get("results", [])) if item]
        return items, page < min(data.get("totalPages") or 1, 500)

    def row(self, name, page, liked):
        today = datetime.date.today()
        day = lambda days: (today + datetime.timedelta(days=days)).isoformat()
        if name == "beliebt":
            return self.page("/discover/trending", page)
        # Hier meint „language“ die Sprache, in der gedreht wurde. Die Texte kommen in der Sprache, die in Seerr eingestellt ist.
        plan = {
            "neue-filme": ("movies", {"primaryReleaseDateGte": day(-120), "primaryReleaseDateLte": day(0)}), "filme": ("movies", {}), "serien": ("tv", {}),
            "neue-serien": ("tv", {"firstAirDateGte": day(-180), "firstAirDateLte": day(0)}), "deutsche-filme": ("movies", {"language": "de"}), "deutsche-serien": ("tv", {"language": "de"}),
            "anime": ("tv", {"language": "ja", "genre": "16"}), "top": ("movies", {"sortBy": "vote_average.desc", "voteCountGte": 1000}),
        }.get(name)
        if plan:
            return self.page(f"/discover/{plan[0]}", page, "movie" if plan[0] == "movies" else "tv", **{"language": None, **plan[1]})
        kinds = {"film-tipps": ["movie"], "serien-tipps": ["tv"], "fuer-dich": ["movie", "tv"]}[name]
        seeds = [entry for entry in liked if entry[0] in kinds][:6]
        if page > 1 or not seeds:
            return [], False
        lists = list(self.workers.map(lambda seed: self.quietly(lambda: self.page(f"/{seed[0]}/{seed[1]}/recommendations", 1, seed[0])[0]) or [], seeds))
        known, found = set(liked), []
        for index in range(20):
            for items in lists:
                if index < len(items) and (key := (items[index]["type"], items[index]["tmdbId"])) not in known:
                    known.add(key)
                    found.append(items[index])
        # „Für dich“ zeigt anderes als die beiden Reihen davor.
        return (found[20:50] if name == "fuer-dich" else found[:30]), False

    @staticmethod
    def quietly(work):
        try:
            return work()
        except Problem:
            return None

    def similar_names(self, title, names):
        """Die Suche von TMDB verzeiht keinen Tippfehler. Deshalb fragt das hier mit verbesserten Wörtern und mit je einem Wort weniger nach und behält nur, was der Eingabe ähnelt."""
        typed = words(title)
        known = sorted({word for name in names() or () for word in words(name) if len(word) > 3})
        better = [word if len(word) < 4 or word in known else next(iter(difflib.get_close_matches(word, known, 1, 0.8)), word) for word in typed]
        tries = [" ".join(better)] if better != typed else []
        if len(typed) > 1:
            tries += [" ".join(typed[:index] + typed[index + 1:]) for index in range(min(len(typed), 6))]
            tries += sorted((word for word in typed if len(word) > 3), key=len)[:3]
        found = self.workers.map(lambda text: self.quietly(lambda: self.page("/search", 1, query=text)[0]) or [], dict.fromkeys(tries))
        items = {(item["type"], item["tmdbId"]): item for page in found for item in page}.values()
        rated = [(closeness(item, title), item) for item in items]
        return [item for close, item in sorted(rated, key=lambda entry: -entry[0]) if close]

    def search(self, query, page, names=tuple):
        wanted = parse(query)
        if wanted["tmdb"] or wanted["tvdb"]:
            items, more = self.page("/search", 1, query=f"tmdb:{wanted['tmdb']}" if wanted["tmdb"] else f"tvdb:{wanted['tvdb']}")
            return wanted, items, False
        if not wanted["title"]:
            return wanted, [], False
        items, more = self.page("/search", page, query=wanted["title"])
        if wanted["year"] and page == 1 and not any(item["year"] == wanted["year"] for item in items):
            # Die Zahl kann auch zum Titel gehören, wie bei „Blade Runner 2049“. Sonst steht der Film aus diesem Jahr weiter hinten.
            items = self.page("/search", 1, query=f"{wanted['title']} {wanted['year']}")[0] + items
            for further in range(2, 4) if more else ():
                if any(item["year"] == wanted["year"] and rank(item, wanted["title"], None)[0] < 3 for item in items):
                    break
                items += (self.quietly(lambda: self.page("/search", further, query=wanted["title"])) or ([],))[0]
        if page == 1 and (len(items) < 5 or not any(rank(item, wanted["title"], None)[0] < 3 for item in items)):
            items += self.similar_names(wanted["title"], names)
        if wanted["episode"] or wanted["absolute"]:
            items = [item for item in items if item["type"] == "tv"]
        if wanted["whole"]:
            # Zuerst, was genau so heißt, dann die Serie mit diesem Namen, danach die übrigen Filme, die TMDB mit der Zahl findet, wie „John Wick: Kapitel 4“.
            films, further = self.page("/search", page, query=wanted["whole"])
            films = [item for item in films if item["type"] == "movie"]
            if not films and page == 1:
                films = [item for item in self.similar_names(wanted["whole"], names) if item["type"] == "movie"]
            first = [item for item in films if rank(item, wanted["whole"], None)[0] < 2]
            shows = sorted(items, key=lambda item: rank(item, wanted["title"], None))
            named = [item for item in shows if rank(item, wanted["title"], None)[0] == 0]
            return wanted, list({(item["type"], item["tmdbId"]): item for item in first + named + films + shows}.values()), more or further
        items = list({(item["type"], item["tmdbId"]): item for item in items}.values())

        def order(item):
            place, other = rank(item, wanted["title"], wanted["year"])
            return place, other, -closeness(item, wanted["title"]) if place == 3 else 0
        return wanted, sorted(items, key=order) if page == 1 else items, more

    def details(self, kind, id):
        data = self.get(f"/{kind}/{id}", {"language": "de"}) or {}
        item = self.item(data, kind)
        if not item:
            raise Problem(404, "unknown")
        ratings = (data.get("releases") or data.get("contentRatings") or {}).get("results") or []
        german = next((entry for entry in ratings if entry.get("iso_3166_1") == "DE"), {})
        marks = [german.get("rating")] + [date.get("certification") for date in german.get("release_dates") or []]
        ages = [int(mark) for mark in marks if mark and str(mark).isdigit()]
        trailer = next((video.get("url") for video in data.get("relatedVideos") or [] if video.get("type") == "Trailer" and str(video.get("url")).startswith("https://")), None)
        runtime = data.get("runtime") or next(iter(data.get("episodeRunTime") or []), None)
        external = data.get("externalIds") or {}
        item.update(
            tvdbId=external.get("tvdbId") if kind == "tv" else None, imdbId=external.get("imdbId") or data.get("imdbId"), age=max(ages) if ages else None, runtime=runtime or None,
            genres=[genre["name"] for genre in data.get("genres") or [] if genre.get("name")], trailer=trailer,
            cast=[{"name": person.get("name"), "role": person.get("character") or None, "picture": picture(person.get("profilePath"), "w185")} for person in (data.get("credits") or {}).get("cast", [])[:20]],
            seasons=[{"number": season["seasonNumber"], "name": season.get("name"), "episodes": season.get("episodeCount") or 0, "poster": picture(season.get("posterPath"), "w342")}
                     for season in data.get("seasons") or [] if season.get("seasonNumber") is not None and season.get("episodeCount")] if kind == "tv" else [],
        )
        return item

    def season(self, id, number):
        data = self.get(f"/tv/{id}/season/{number}", {"language": "de"}, seconds=1800) or {}
        return [{
            "season": number, "episode": entry["episodeNumber"], "title": entry.get("name"), "overview": entry.get("overview") or None, "date": entry.get("airDate") or None,
            "picture": picture(entry.get("stillPath"), "w400"), "rating": round(entry["voteAverage"], 1) if entry.get("voteAverage") else None,
        } for entry in data.get("episodes") or [] if entry.get("episodeNumber")]

    def similar(self, kind, id):
        return (self.quietly(lambda: self.page(f"/{kind}/{id}/similar", 1, kind)[0]) or [])[:20]

    def allows(self, user, item):
        """Altersfreigabe aus Jellyfin. Die Zahlen der FSK sind dort dieselben."""
        if user.limit is None and not user.blocks_unrated:
            return True
        age = item["age"] if "age" in item else (self.quietly(lambda: self.details(item["type"], item["tmdbId"])) or {}).get("age")
        # Ohne Angabe lässt sich nichts prüfen. Wer eine Grenze hat, sieht solche Titel nicht.
        return age is not None and (user.limit is None or age <= user.limit)

    def allowed(self, user, items):
        if user.limit is None and not user.blocks_unrated:
            return items
        return [item for item, fits in zip(items, self.workers.map(lambda item: self.allows(user, item), items)) if fits]


# Quellensuche über Radarr und Sonarr

class Arr:
    def __init__(self, settings):
        def service(name):
            address, key = settings.get(f"{name}_URL"), settings.get(f"{name}_KEY")
            return Service(address, {"X-Api-Key": key}) if address and key else None
        self.settings, self.radarr, self.sonarr = settings, service("RADARR"), service("SONARR")

    def can(self, kind):
        return bool(self.radarr if kind == "movie" else self.sonarr)

    def choices(self, service, name):
        """Profil und Ordner. Ohne Angabe die ersten, die der Dienst kennt."""
        profile = self.settings.get(f"{name}_PROFIL") or next((entry["id"] for entry in service.get("/api/v3/qualityprofile") or []), None)
        folder = self.settings.get(f"{name}_ORDNER") or next((entry["path"] for entry in service.get("/api/v3/rootfolder") or []), None)
        if not profile or not folder:
            raise Problem(500, "setup")
        return {"qualityProfileId": int(profile), "rootFolderPath": folder}

    def start(self, wanted, episodes):
        """Trägt den Titel unbeobachtet ein, falls er fehlt, und sucht genau ihn. Liefert, womit sich der Stand abfragen lässt."""
        if wanted["type"] == "movie":
            service = self.radarr
            known = service.get("/api/v3/movie", {"tmdbId": wanted["tmdbId"]}) or []
            if not known:
                data = service.get("/api/v3/movie/lookup/tmdb", {"tmdbId": wanted["tmdbId"]})
                known = [service.send("POST", "/api/v3/movie", body={**data, **self.choices(service, "RADARR"), "monitored": False, "minimumAvailability": "released", "addOptions": {"searchForMovie": False}})]
            command = service.send("POST", "/api/v3/command", body={"name": "MoviesSearch", "movieIds": [known[0]["id"]]})
            return service, command["id"], {"movieId": known[0]["id"]}
        service = self.sonarr
        if not wanted.get("tvdbId"):
            raise Problem(422, "mapping")
        known = service.get("/api/v3/series", {"tvdbId": wanted["tvdbId"]}) or []
        if not known:
            data = next(iter(service.get("/api/v3/series/lookup", {"term": f"tvdb:{wanted['tvdbId']}"}) or []), None)
            if not data or data.get("tvdbId") != wanted["tvdbId"]:
                raise Problem(422, "mapping")
            for season in data.get("seasons") or []:
                season["monitored"] = False
            known = [service.send("POST", "/api/v3/series", body={
                **data, **self.choices(service, "SONARR"), "monitored": False, "seasonFolder": True, "seriesType": "anime" if wanted.get("isAnime") else "standard",
                "addOptions": {"monitor": "none", "searchForMissingEpisodes": False}})]
        id, episode = known[0]["id"], None
        for _ in range(20):
            # Nach dem Eintragen lädt Sonarr die Folgen erst noch.
            if entries := service.get("/api/v3/episode", {"seriesId": id}):
                episode = self.match(entries, wanted, episodes)
                break
            time.sleep(1.5)
        if not episode:
            raise Problem(422, "mapping")
        command = service.send("POST", "/api/v3/command", body={"name": "EpisodeSearch", "episodeIds": [episode["id"]]})
        return service, command["id"], {"episodeId": episode["id"]}

    @staticmethod
    def match(entries, wanted, episodes):
        """TMDB und TheTVDB zählen Staffeln manchmal anders. Passt das Datum nicht, entscheidet das Datum, und nur, wenn es eindeutig ist."""
        date = next((entry["date"] for entry in episodes if entry["episode"] == wanted["episode"]), None)
        same = next((entry for entry in entries if entry.get("seasonNumber") == wanted["season"] and entry.get("episodeNumber") == wanted["episode"]), None)

        def apart(entry):
            if not date or not entry.get("airDate"):
                return 0
            return abs((datetime.date.fromisoformat(entry["airDate"][:10]) - datetime.date.fromisoformat(date[:10])).days)
        if same and apart(same) <= 3:
            return same
        dated = [entry for entry in entries if entry.get("seasonNumber") and date and (entry.get("airDate") or "")[:10] == date[:10]]
        return dated[0] if len(dated) == 1 else None

    def place(self, wanted, episodes):
        """Staffel und Folge in der Zählung von Sonarr. Kennt er die Serie noch nicht, bleibt es bei der von TMDB."""
        if self.sonarr and wanted.get("tvdbId") and (series := self.sonarr.get("/api/v3/series", {"tvdbId": wanted["tvdbId"]})):
            if hit := self.match(self.sonarr.get("/api/v3/episode", {"seriesId": series[0]["id"]}) or [], wanted, episodes):
                return hit["seasonNumber"], hit["episodeNumber"]
        return wanted["season"], wanted["episode"]

    def absolute(self, tvdb, number):
        """Staffel und Folge zu einer durchgezählten Nummer. Nur wenn Sonarr sie bestätigt, geraten wird nicht."""
        if not self.sonarr or not tvdb:
            return None
        series = self.sonarr.get("/api/v3/series", {"tvdbId": tvdb}) or []
        for entry in self.sonarr.get("/api/v3/episode", {"seriesId": series[0]["id"]}) or [] if series else []:
            if entry.get("absoluteEpisodeNumber") == number and entry.get("seasonNumber"):
                return entry["seasonNumber"], entry["episodeNumber"]
        return None


class Fetcher:
    """Der Abrufdienst auf diesem Server. Er sucht und prüft selbst, sobald in Jellyfin jemand nach einem Titel sucht. Unter /bereit steht, ob er gerade prüft."""

    def __init__(self, settings):
        self.service = Service(settings["ABRUF_URL"]) if settings.get("ABRUF_URL") else None

    def state(self):
        """(prüft gerade etwas, Zahl der Erfolge)"""
        data = self.service.get("/bereit") or {}
        return bool(data.get("pruefung")), (data.get("katalog") or 0) + ((data.get("status") or {}).get("Erfolg") or 0)

    @staticmethod
    def question(details, place):
        """So genau versteht er es: „Dark (2017) S01E03“. Ohne Folge nähme er die erste, ohne Jahr womöglich einen gleichnamigen Film."""
        text = details["title"] + (f" ({details['year']})" if details["year"] else "")
        return text + (f" S{place[0]:02}E{place[1]:02}" if place else "")


class Job:
    """Eine Quellensuche. Mehrere Benutzer können auf dieselbe warten."""

    def __init__(self, key, wanted):
        self.key, self.wanted, self.state, self.code, self.retry = key, wanted, "queued", None, None
        self.waiting, self.stopped, self.created = {}, threading.Event(), time.time()

    @property
    def is_over(self):
        return self.state in ("ready", "failed")


class Jobs:
    def __init__(self, jellyfin, catalog, arr, settings):
        self.jellyfin, self.catalog, self.arr, self.fetcher = jellyfin, catalog, arr, Fetcher(settings)
        # So lange darf der Abrufdienst untätig sein, bis die Suche als erfolglos gilt. Davor schlägt er Titel und Folgen nach.
        self.idle = float(settings.get("ABRUF_RUHE_SEKUNDEN") or 75)
        self.limit = float(settings.get("SUCHE_HOECHSTENS_SEKUNDEN") or 900)
        self.grace = float(settings.get("SUCHE_NACHLAUF_SEKUNDEN") or 240)
        self.library_wait = float(settings.get("BIBLIOTHEK_WARTEN_SEKUNDEN") or 45)
        self.pause = float(settings.get("SUCHE_PAUSE_SEKUNDEN") or 3600)
        self.patience = float(settings.get("SUCHE_VERLASSEN_SEKUNDEN") or 180)
        self.beat = float(settings.get("SUCHE_TAKT_SEKUNDEN") or 2)
        self.lock, self.jobs, self.requests, self.failed = threading.Lock(), {}, {}, {}

    def resolve(self, user, wanted):
        if found := self.jellyfin.find(user, wanted):
            return {"status": "ready", "itemId": found[0], "isChecked": found[1]}
        key = (wanted["type"], wanted["tmdbId"], wanted.get("season"), wanted.get("episode"))
        with self.lock:
            now = time.time()
            self.sweep(now)
            code, until = self.failed.get(key, (None, 0))
            if until > now and key not in self.jobs:
                return {"status": "failed", "code": code, "retryAfter": int(until - now)}
            mine = [(id, job) for id, (owner, job, _) in self.requests.items() if owner.id == user.id]
            # Ein Doppelklick bekommt denselben Auftrag noch einmal.
            for id, job in mine:
                if job.key == key and not job.is_over:
                    return self.describe(id, job)
            if sum(not job.is_over for _, job in mine) >= 3:
                raise Problem(429, "limit", 30)
            job = self.jobs.get(key)
            if not job:
                job = self.jobs[key] = Job(key, wanted)
                threading.Thread(target=self.run, args=(job, user), daemon=True).start()
            id = secrets.token_urlsafe(18)
            job.waiting[id] = user.id
            self.requests[id] = (user, job, now)
            return self.describe(id, job)

    def sweep(self, now):
        """Wer drei Minuten nicht mehr fragt, wartet nicht mehr, zum Beispiel weil das Gerät aus ist."""
        for id, (_, _, seen) in list(self.requests.items()):
            if now - seen > self.patience:
                self.leave(id)

    def rest(self, job):
        """Pause bis zum nächsten Blick. True: Niemand wartet mehr."""
        with self.lock:
            self.sweep(time.time())
        return job.stopped.wait(self.beat)

    def describe(self, id, job):
        return {"requestId": id, "status": job.state, "retryAfter": max(int(self.beat), 1), **({"code": job.code} if job.code else {})}

    def mine(self, user, id):
        owner, job, _ = self.requests.get(id, (None, None, None))
        # Fremde Aufträge gibt es für niemanden, auch nicht als „verboten“.
        if not owner or owner.id != user.id:
            raise Problem(404, "unknown")
        return job

    def status(self, user, id):
        with self.lock:
            job = self.mine(user, id)
            self.requests[id] = (user, job, time.time())
            answer = self.describe(id, job)
            if job.state == "failed" and job.retry:
                answer["retryAfter"] = int(job.retry)
        if answer["status"] == "ready":
            # Jeder bekommt nur, was er selbst in Jellyfin sehen darf.
            found = self.jellyfin.find(user, job.wanted, is_fresh=True)
            answer.update({"itemId": found[0], "isChecked": found[1]} if found else {"status": "failed", "code": "forbidden"})
        return answer

    def cancel(self, user, id):
        with self.lock:
            self.mine(user, id)
            self.leave(id)

    def leave(self, id):
        _, job, _ = self.requests.pop(id)
        job.waiting.pop(id, None)
        # Wartet niemand mehr, fragt hier auch niemand weiter nach.
        if not job.waiting:
            job.stopped.set()
            if self.jobs.get(job.key) is job:
                del self.jobs[job.key]

    def finish(self, job, state, code=None, retry=None):
        with self.lock:
            job.state, job.code, job.retry = state, code, retry
            if self.jobs.get(job.key) is job:
                del self.jobs[job.key]
            if state == "failed" and code in ("noSource", "timeout") and not job.stopped.is_set():
                job.retry = self.pause
                self.failed[job.key] = (code, time.time() + self.pause)
            elif state == "ready":
                self.failed.pop(job.key, None)

    def run(self, job, user):
        try:
            state, code, retry = self.work(job, user)
        except Problem as problem:
            state, code, retry = "failed", problem.code, problem.retry
        except Exception as error:
            # Nur die Art des Fehlers, nie Titel, Adressen oder Tokens.
            print(f"Quellensuche abgebrochen: {type(error).__name__}", flush=True)
            state, code, retry = "failed", "error", None
        self.finish(job, state, code, retry)

    def arrived(self, job, user, seconds):
        """Wartet, bis der Titel in Jellyfin steht."""
        end = time.time() + seconds
        while True:
            if self.jellyfin.find(user, job.wanted, is_fresh=True):
                return True
            if time.time() >= end or self.rest(job):
                return False

    def fetch(self, job, user, details, episodes, end):
        """Fragt den Abrufdienst nach genau diesem Titel und folgt dem, was er tut."""
        wanted, asked = job.wanted, set()
        while True:
            place = self.arr.place(wanted, episodes) if wanted["type"] == "tv" else None
            if place in asked:
                return "failed", "noSource", None
            asked.add(place)
            wanted["place"] = place
            if self.jellyfin.find(user, wanted, is_fresh=True):
                return "ready", None, None
            _, before = self.fetcher.state()
            job.state = "searching"
            self.jellyfin.ask_for(user, self.fetcher.question(details, place))
            quiet, misses, has_started = time.time(), 0, False
            while True:
                if time.time() >= end:
                    return "failed", "timeout", None
                if self.rest(job):
                    return "failed", "cancelled", None
                if self.jellyfin.find(user, wanted, is_fresh=True):
                    return "ready", None, None
                try:
                    (is_busy, successes), misses = self.fetcher.state(), 0
                except Problem:
                    # Ein kurzer Aussetzer beendet die Suche nicht.
                    misses += 1
                    if misses > 5:
                        raise
                    continue
                if is_busy:
                    quiet, job.state, has_started = time.time(), "checking", True
                # Nach einem Erfolg braucht Jellyfin noch etwas, bis der Titel dort steht.
                elif time.time() - quiet > (self.grace if successes > before else self.idle / 2 if has_started else self.idle):
                    break
            # Bei Serien kennt Sonarr nach dem ersten Mal die Folgen. Zählt er anders, lohnt eine zweite Frage.
            if place is None:
                return "failed", "noSource", None

    def work(self, job, user):
        wanted, end = job.wanted, time.time() + self.limit
        details = self.catalog.details(wanted["type"], wanted["tmdbId"])
        wanted.update(tvdbId=wanted.get("tvdbId") or details["tvdbId"], isAnime=details["isAnime"])
        episodes = self.catalog.season(wanted["tmdbId"], wanted["season"]) if wanted["type"] == "tv" else []
        if wanted["type"] == "tv":
            episode = next((entry for entry in episodes if entry["episode"] == wanted["episode"]), None)
            if not episode:
                return "failed", "unknown", None
        date = episode["date"] if wanted["type"] == "tv" else details["date"]
        if date and date[:10] > datetime.date.today().isoformat():
            return "failed", "notAired", None
        # Zuerst der Weg, den der vorhandene Abrufdienst schon kennt: einmal in Jellyfin danach suchen.
        job.state = "searching"
        if self.fetcher.service:
            return self.fetch(job, user, details, episodes, end)
        self.jellyfin.ask_for(user, details["title"])
        if self.arrived(job, user, self.library_wait):
            return "ready", None, None
        if job.stopped.is_set():
            return "failed", "cancelled", None
        if not self.arr.can(wanted["type"]):
            return "failed", "noSource", None
        service, command, place = self.arr.start(wanted, episodes)
        done = None
        while time.time() < end:
            if self.rest(job):
                return "failed", "cancelled", None
            if done is None:
                state = (service.get(f"/api/v3/command/{command}") or {}).get("status")
                if state in ("failed", "aborted", "cancelled", "orphaned"):
                    return "failed", "unavailable", None
                if state == "completed":
                    done, job.state = time.time(), "checking"
            if self.jellyfin.find(user, wanted, is_fresh=True):
                return "ready", None, None
            if done and time.time() - done > self.grace:
                queue = (service.get("/api/v3/queue", {"pageSize": 200, "includeUnknownMovieItems": "false"}) or {}).get("records") or []
                if not any(all(entry.get(key) == value for key, value in place.items()) for entry in queue):
                    return "failed", "noSource", None
        return "failed", "timeout", None


# Schnittstelle

class App:
    def __init__(self, settings):
        self.jellyfin, self.catalog, self.arr = Jellyfin(settings), Catalog(settings), Arr(settings)
        self.jobs = Jobs(self.jellyfin, self.catalog, self.arr, settings)

    def mark(self, user, items):
        """Schreibt dazu, was schon in Jellyfin steht. Ist Jellyfin gerade langsam, fehlt es einfach."""
        index = Catalog.quietly(lambda: self.jellyfin.index(user)) or {}
        for item in items:
            hit = index.get((item["type"], "tmdb", str(item["tmdbId"])))
            item["library"] = None if not hit else "checked" if hit[1] else "unchecked"
            item["itemId"] = hit[0] if hit else None
        return items

    def answer(self, method, path, query, body, token):
        user = self.jellyfin.user(token)
        parts = path.strip("/").split("/")[2:]
        number = lambda text: int(text) if str(text).isdigit() and int(text) < 10 ** 9 else self.fail()
        page = min(max(int(query.get("page", "1")) if query.get("page", "1").isdigit() else 1, 1), 500)
        match (method, *parts):
            case ("GET", "capabilities"):
                return {"name": "pluuu-entdecken", "version": VERSION, "canSearchMovies": self.arr.can("movie"), "canSearchSeries": self.arr.can("tv")}
            case ("GET", "discover"):
                return {"rows": [{"id": id, "title": title, "type": kind} for id, (title, kind) in Catalog.ROWS.items()]}
            case ("GET", "discover", name) if name in Catalog.ROWS:
                items, more = self.catalog.row(name, page, self.jellyfin.liked(user) if name in ("film-tipps", "serien-tipps", "fuer-dich") else [])
                return {"items": self.mark(user, self.catalog.allowed(user, [dict(item) for item in items])), "hasMore": more}
            case ("GET", "search"):
                wanted, items, more = self.catalog.search(query.get("query", "")[:200], page, lambda: Catalog.quietly(lambda: self.jellyfin.names(user)))
                items = self.mark(user, self.catalog.allowed(user, [dict(item) for item in items]))
                place = (wanted["season"], wanted["episode"]) if wanted["episode"] else None
                if wanted["absolute"] and items and items[0]["type"] == "tv" and rank(items[0], wanted["title"], None)[0] == 0:
                    details = Catalog.quietly(lambda: self.catalog.details("tv", items[0]["tmdbId"])) or {}
                    place = Catalog.quietly(lambda: self.arr.absolute(details.get("tvdbId"), wanted["absolute"]))
                return {"items": items, "hasMore": more, "episode": {"season": place[0], "episode": place[1]} if place else None}
            case ("GET", ("movie" | "tv") as kind, id):
                item = dict(self.catalog.details(kind, number(id)))
                if not self.catalog.allows(user, item):
                    raise Problem(403, "forbidden")
                self.mark(user, [item])
                item["similar"] = self.mark(user, self.catalog.allowed(user, [dict(entry) for entry in self.catalog.similar(kind, number(id))]))
                return item
            case ("GET", "tv", id, "season", season):
                if not self.catalog.allows(user, self.catalog.details("tv", number(id))):
                    raise Problem(403, "forbidden")
                return {"episodes": self.catalog.season(number(id), number(season))}
            case ("POST", "resolve"):
                return self.jobs.resolve(user, self.wanted(user, body))
            case ("GET", "resolve", id):
                return self.jobs.status(user, id)
            case ("DELETE", "resolve", id):
                self.jobs.cancel(user, id)
                return {}
        raise Problem(404, "unknown")

    @staticmethod
    def fail():
        raise Problem(400, "invalid")

    def wanted(self, user, body):
        whole = lambda name, least: body[name] if type(body.get(name)) is int and least <= body[name] < 10 ** 9 else None
        if not isinstance(body, dict) or body.get("type") not in ("movie", "tv") or not whole("tmdbId", 1):
            self.fail()
        wanted = {"type": body["type"], "tmdbId": body["tmdbId"], "tvdbId": whole("tvdbId", 1)}
        if body["type"] == "tv":
            wanted.update(season=whole("season", 0), episode=whole("episode", 1))
            if wanted["season"] is None or wanted["episode"] is None:
                self.fail()
        details = self.catalog.details(body["type"], body["tmdbId"])
        if not self.catalog.allows(user, details):
            raise Problem(403, "forbidden")
        # Die Kennungen müssen zusammenpassen, sonst käme am Ende eine andere Serie.
        if wanted["tvdbId"] and details["tvdbId"] and wanted["tvdbId"] != details["tvdbId"]:
            self.fail()
        wanted["tvdbId"] = details["tvdbId"]
        return wanted


def token_of(headers):
    match = re.search(r'\bToken="?([A-Za-z0-9_\-]+)"?', headers.get("Authorization") or "")
    return match[1] if match else None


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    timeout = 60
    app = None

    # Weder Suchbegriffe noch Tokens ins Protokoll.
    def log_message(self, *_):
        pass

    def reply(self, status, data, retry=None):
        body = json.dumps(data, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        if retry:
            self.send_header("Retry-After", str(int(retry)))
        self.end_headers()
        self.wfile.write(body)

    def handle_request(self):
        try:
            length = int(self.headers.get("Content-Length") or 0)
            if length > 10_000:
                self.close_connection = True
                raise Problem(413, "invalid")
            text = self.rfile.read(length) if length else b""
            url = urllib.parse.urlsplit(self.path)
            if not url.path.startswith("/api/v1/"):
                raise Problem(404, "unknown")
            try:
                body = json.loads(text) if text else {}
            except ValueError:
                raise Problem(400, "invalid") from None
            query = {key: values[0] for key, values in urllib.parse.parse_qs(url.query).items()}
            self.reply(200, self.app.answer(self.command, url.path, query, body, token_of(self.headers)))
        except Problem as problem:
            status = problem.status if problem.code != "upstream" or problem.status == 404 else 502
            self.reply(status, {"code": problem.code}, problem.retry)
        except (ConnectionError, TimeoutError):
            self.close_connection = True
        except Exception as error:
            print(f"Fehler: {type(error).__name__}", flush=True)
            self.reply(500, {"code": "error"})

    do_GET = do_POST = do_DELETE = handle_request


def serve(settings):
    app = App(settings)
    handler = type("Bound", (Handler,), {"app": app})
    server = ThreadingHTTPServer((settings.get("ADRESSE") or "127.0.0.1", int(settings.get("PORT") or 8790)), handler)
    server.daemon_threads = True
    return server


if __name__ == "__main__":
    missing = [name for name in ("JELLYFIN_URL", "SEERR_URL", "SEERR_KEY") if not os.environ.get(name)]
    if missing:
        raise SystemExit("Es fehlt: " + ", ".join(missing))
    running = serve(os.environ)
    print(f"Pluuu Entdecken hört auf {running.server_address[0]}:{running.server_address[1]}", flush=True)
    running.serve_forever()
