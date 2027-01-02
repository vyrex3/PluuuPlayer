"""Spielt Trakt, Simkl, WeTrakr und AniList für Prüfungen nach, mit erfundenen Titeln und ohne echte Konten.

demo_server.py bindet diese Datei ein und leitet alles unter /tracker/<Rechner des Dienstes>/<Pfad> hierher.
Jeder Anmeldecode ist nach der zweiten Nachfrage bestätigt. Das Token heißt immer "demo-tracker".
"""
import datetime
import json
import re
import urllib.parse
import urllib.request
from urllib.parse import parse_qs, unquote

NOW = datetime.datetime.now(datetime.timezone.utc)
# (Nummer, Titel, Jahr, Bewertung, Minuten, Folgen, Beschreibung). Die Hälfte davon liegt auch auf dem Beispielserver.
MOVIES = [
    (1, "Nordlicht", 2025, 8.1, 132, None, "Eine Funkerin auf einer abgelegenen Polarstation empfängt ein Signal, das es nicht geben dürfte."),
    (2, "Salzwind", 2023, 7.4, 98, None, "Ein Leuchtturmwärter findet eine Flaschenpost, die an ihn adressiert ist."),
    (3, "Neonregen", 2026, 7.9, 121, None, "In einer Stadt ohne Schlaf jagt eine Kurierfahrerin ihrem eigenen Paket hinterher."),
    (4, "Der gläserne Berg", 2026, 8.6, 141, None, "Vier Freunde brechen zu einem Gipfel auf, den keine Karte kennt."),
    (5, "Mitternachtsmarkt", 2024, 7.1, 104, None, "Einmal im Jahr öffnet ein Markt, auf dem man Erinnerungen tauschen kann."),
    (6, "Papierdrachen", 2022, 7.7, 95, None, "Zwei Geschwister bauen aus alten Briefen einen Drachen, der wirklich fliegt."),
    (7, "Kometenjahr", 2025, 8.0, 117, None, "Alle 76 Jahre bleibt im Dorf für eine Nacht die Zeit stehen."),
    (8, "Die leise Maschine", 2026, 6.9, 109, None, "Ein Uhrmacher repariert ein Gerät, von dem niemand weiß, was es tut."),
]
SHOWS = [
    (1, "Hafenviertel", 2024, 7.9, 48, 16, "Zwischen Kränen und Containern sucht eine Zöllnerin nach einer verschwundenen Ladung."),
    (2, "Orbit Neun", 2025, 8.8, 55, 8, "Die Besatzung einer Station merkt, dass sie einen zu viel zählt."),
    (3, "Waldgrenze", 2026, 7.5, 42, 10, "Oberhalb der Baumgrenze gelten andere Regeln."),
    (4, "Das zweite Büro", 2025, 8.3, 26, 24, "Eine Behörde, die es nicht gibt, sucht dringend Verstärkung."),
    (5, "Flutlicht", 2023, 7.2, 45, 30, "Ein Verein steigt ab, eine Stadt rückt zusammen."),
    (6, "Sternwarte 12", 2026, 8.1, 50, 6, "Jede Nacht um drei antwortet jemand."),
]
ANIME = [
    (1, "Klingen im Nebel", 2025, 8.7, 24, 24), (2, "Sternenpostamt", 2024, 8.2, 24, 12), (3, "Mecha Garten Season 2", 2026, 7.8, 24, 13),
    (4, "Fuchsfeuer", 2025, 8.4, 23, 12), (5, "Turbo Ramen", 2022, 7.6, 12, 26), (6, "Die letzte Teezeremonie", 2023, 9.0, 118, None),
]
GENRES = ["drama", "science-fiction", "mystery"]
# Was gerade auf der Merkliste steht, je Dienst.
LISTS = {service: {("movie", 4), ("show", 2)} for service in ("trakt", "simkl", "wetrakr")} | {"anilist": {4, 6}}
RATINGS = []
POLLS = {}
# So oft muss die App nachfragen, bis die Anmeldung bestätigt ist.
WAITS = 2


def picture(kind, number, shape="Primary"):
    return f"http://127.0.0.1:8097/Items/t{kind[0]}{number}/Images/{shape}"


def later(hours):
    return (NOW + datetime.timedelta(hours=hours)).strftime("%Y-%m-%dT%H:%M:%S.000Z")


def ids(kind, number):
    base = 1000 if kind == "movie" else 2000
    return {"tmdb": base + number, "imdb": f"tt{base + number:07}"} | ({} if kind == "movie" else {"tvdb": base + number})


def trakt(kind, row):
    number, title, year, rating, minutes, episodes, text = row
    return {"title": title, "year": year, "ids": {"trakt": number, "slug": f"{kind}-{number}", **ids(kind, number)}, "rating": rating, "runtime": minutes, "overview": f"English text about {title}.",
            "genres": GENRES, "trailer": "https://youtube.com/watch?v=demo", "images": {"poster": [picture(kind, number)], "fanart": [picture(kind, number, "Backdrop")]}} | ({"aired_episodes": episodes} if episodes else {})


def simkl(kind, row):
    number, title, year, rating, minutes, episodes = row[:6]
    return {"title": title, "poster": picture(kind, number), "fanart": picture(kind, number, "Backdrop"), "ids": {"simkl_id": number, "slug": f"{kind}-{number}", **{key: str(value) for key, value in ids(kind, number).items()}},
            "release_date": f"03/14/{year}", "runtime": f"{minutes // 60}h {minutes % 60}m" if minutes >= 60 else f"{minutes}m", "watched": 9000 // number, "ratings": {"imdb": {"rating": rating, "votes": 100}},
            "genres": ["Drama", "Mystery"], "overview": row[6] if len(row) > 6 else f"Alles über {title}.", "trailer": "demo"} | ({"total_episodes": episodes} if episodes else {})


def wetrakr(kind, row):
    number, title, year, rating, minutes, episodes, text = row
    return {"id": 5000 + number + (100 if kind == "show" else 0), "type": kind, "title": title, "ids": ids(kind, number), "rating": rating, "genres": ["Drama", "Mystery"], "overview": text, "adult": False,
            "poster_path": f"/{kind}{number}.jpg", "backdrop_path": f"/{kind}{number}b.jpg", "people_watched": 400 // number, "people_planning": 900 // number,
            "videos": [{"site": "YouTube", "type": "Trailer", "key": "demo", "iso_639_1": "de"}]} | (
        {"release_date": f"{year}-03-14T00:00:00.000Z", "runtime": minutes} if kind == "movie" else {"first_air_date": f"{year}-03-14T00:00:00.000Z", "episode_run_time": [minutes], "number_of_episodes": episodes})


def anilist(row, airing=False):
    number, title, year, rating, minutes, episodes = row
    return {"id": number, "idMal": 700 + number, "title": {"romaji": f"{title} (Romaji)", "english": title}, "coverImage": {"extraLarge": picture("anime", number)}, "bannerImage": picture("anime", number, "Backdrop"),
            "averageScore": int(rating * 10), "episodes": episodes, "duration": minutes, "seasonYear": year, "format": "TV" if episodes else "MOVIE", "genres": ["Action", "Slice of Life"], "type": "ANIME", "isAdult": False,
            "description": f"{title} erzählt von Mut.<br><br>Und von &amp; Freundschaft.", "trailer": {"id": "demo", "site": "youtube"}, "siteUrl": f"https://anilist.co/anime/{number}",
            "nextAiringEpisode": {"airingAt": int(NOW.timestamp()) + 90000 * number, "episode": 5 + number} if airing else None}


def find(rows, number):
    return next((row for row in rows if row[0] == number), None)


def device(path, body):
    code = body.get("code") or body.get("device_code") or "geraet"
    if path.endswith(("device/code", "oauth2/device")):
        POLLS.clear()
        return 200, {"device_code": "geraet", "user_code": "PLUUU-42", "verification_url": "https://example.invalid/aktivieren", "verification_uri": "https://example.invalid/aktivieren", "expires_in": 600, "interval": 1}
    POLLS[code] = POLLS.get(code, 0) + 1
    if POLLS[code] < WAITS:
        return 400, {"error": "authorization_pending"}
    return 200, {"access_token": "demo-tracker", "refresh_token": "neu", "expires_in": 604800}


def change(service, body, isOn):
    for name, kind in (("movies", "movie"), ("shows", "show"), ("anime", "show")):
        for entry in body.get(name, []):
            known = entry.get("ids", {})
            number = known.get("trakt") or known.get("simkl") or known.get("tmdb", 0) % 1000
            (LISTS[service].add if isOn else LISTS[service].discard)((kind, number))


# Angefangene Titel: Neonregen bei 25 %, Hafenviertel S1 E3 bei 40 %. Beides liegt auf dem Beispielserver.
def paused(service):
    if service == "wetrakr":
        return {"movies": [wetrakr("movie", find(MOVIES, 3)) | {"playback": {"status": "paused", "progress_percent": 25, "tracked_at": later(-1)}}],
                "episodes": [{"type": "episode", "id": 9, "season_number": 1, "number": 3, "title": "Lotsen", "show": {"id": 5101, "title": "Hafenviertel", "ids": ids("show", 1)},
                              "playback": {"status": "paused", "progress_percent": 40, "tracked_at": later(-2)}}]}
    make = trakt if service == "trakt" else lambda kind, row: simkl(kind, row) | {"ids": {"simkl": row[0], **{key: str(value) for key, value in ids(kind, row[0]).items()}}}
    return [{"id": 1, "progress": 25, "paused_at": later(-1), "type": "movie", "movie": make("movie", find(MOVIES, 3))},
            {"id": 2, "progress": 40, "paused_at": later(-2), "type": "episode", "episode": {"season": 1, "number": 3, "title": "Lotsen"}, "show": make("show", find(SHOWS, 1))}]


SONG = {"status": "success", "result": {"artist": "Die Leuchttürme", "title": "Salz auf der Haut", "album": "Gezeiten", "release_date": "2024-05-17", "song_link": "https://example.invalid/lied"}}


def answer(method, host, path, query, body, signed):
    """Antwort als (Status, Inhalt, Kopfzeilen)."""
    query = {key: values[0] for key, values in parse_qs(query).items()}
    if host == "api.audd.io":
        return 200, SONG, {}
    if host == "myanimelist.net" and path == "v1/oauth2/token":
        fits = body.get("redirect_uri") == "https://vyrex3.github.io/PluuuPlayer/anmelden/" and body.get("code") == "demo" and len(body.get("code_verifier", "")) >= 43
        return (200, {"access_token": "demo-tracker", "refresh_token": "demo-neu", "expires_in": 2415600}, {}) if fits else (400, {"error": "invalid_request", "gesendet": sorted(body)}, {})
    if "oauth" in path:
        return *device(path, body), {}
    if host == "api.trakt.tv":
        return answer_trakt(method, path, query, body, signed)
    if host in ("api.simkl.com", "data.simkl.in"):
        return answer_simkl(method, host, path, query, body, signed)
    if host == "api.wetrakr.com":
        return answer_wetrakr(method, path, query, body, signed)
    if host == "graphql.anilist.co":
        return answer_anilist(body, signed)
    if host == "api.mymemory.translated.net":
        return 200, translate(query["q"]), {}
    return 404, {}, {}


def paged(rows, query):
    page, limit = int(query.get("page", 1)), int(query.get("limit", 10))
    # Zwei Seiten mit denselben Titeln reichen, um das Blättern zu prüfen.
    return {"X-Pagination-Item-Count": str(len(rows) * 2), "X-Pagination-Page-Count": "2", "X-Pagination-Page": str(page), "X-Pagination-Limit": str(limit)}


def answer_trakt(method, path, query, body, signed):
    own = path.startswith(("sync/", "recommendations/", "calendars/my", "users/me"))
    if own and not signed:
        return 401, {}, {}
    parts = path.split("/")
    if path == "sync/playback":
        return 200, paused("trakt"), {}
    if path == "sync/watchlist" and method == "GET":
        return 200, [{"type": kind, "listed_at": later(-number), kind: trakt(kind, find(MOVIES if kind == "movie" else SHOWS, number))} for kind, number in sorted(LISTS["trakt"])], {}
    if path.startswith("sync/watchlist"):
        change("trakt", body, not path.endswith("remove"))
        return 201, {"added": {}}, {}
    # Eigene Bibliothek: Sammlung, Gesehenes, Bewertungen und zwei Listen
    if method == "GET" and (path.startswith(("sync/collection/", "sync/watched/", "sync/ratings/")) or parts[:2] == ["users", "me"]):
        kind = "movie" if parts[-1] == "movies" else "show"
        rows = MOVIES if kind == "movie" else SHOWS
        if parts[1] == "collection":
            return 200, [{"collected_at" if kind == "movie" else "last_collected_at": later(-24 * row[0]), kind: trakt(kind, row)} for row in rows[:5]], {}
        if parts[1] == "watched":
            return 200, [{"plays": row[0], "last_watched_at": later(-row[0]), kind: trakt(kind, row)} for row in rows[:4]], {}
        if parts[1] == "ratings":
            return 200, [{"rating": 10 - row[0], "rated_at": later(-row[0]), kind: trakt(kind, row)} for row in rows[:3]], {}
        if parts[-1] == "lists":
            return 200, [{"name": "Winterabende", "item_count": 3, "ids": {"trakt": 55}}, {"name": "Leer", "item_count": 0, "ids": {"trakt": 56}}], {}
        return 200, [{"type": "movie", "listed_at": later(-row[0]), "movie": trakt("movie", row)} for row in MOVIES[2:4]] + [{"type": "show", "listed_at": later(-9), "show": trakt("show", SHOWS[1])}], {}
    if path.startswith("sync/collection"):
        RATINGS.append({"sammlung": body, "weg": path.endswith("remove")})
        return 201, {"added": {}}, {}
    if path == "sync/ratings":
        RATINGS.append({"trakt": body})
        return 201, {}, {}
    if parts[0] == "recommendations":
        rows, kind = (MOVIES, "movie") if parts[1] == "movies" else (SHOWS, "show")
        return 200, [trakt(kind, row) for row in reversed(rows)], {}
    if parts[0] == "calendars":
        return 200, [{"first_aired": later(5 + 24 * n), "episode": {"season": 1, "number": 3 + n, "title": "Folge"}, "show": trakt("show", row)} for n, row in enumerate(SHOWS[:4])], {}
    if parts[0] == "search":
        term = query.get("query", "").lower()
        return 200, [{"type": kind, "score": 1, kind: trakt(kind, row)} for kind, rows in (("movie", MOVIES), ("show", SHOWS)) for row in rows if term in row[1].lower()], {}
    rows, kind = (MOVIES, "movie") if parts[0] == "movies" else (SHOWS, "show")
    if len(parts) == 2 and parts[1] in ("trending", "popular", "anticipated", "boxoffice"):
        extra = {"trending": "watchers", "anticipated": "list_count", "boxoffice": "revenue"}.get(parts[1])
        found = [trakt(kind, row) if extra is None else {extra: 24_000_000 // row[0] if extra == "revenue" else 2400 // row[0], kind: trakt(kind, row)} for row in rows]
        return 200, found, paged(rows, query)
    row = find(rows, int(parts[1])) if parts[1].isdigit() else None
    if row is None:
        return 404, {}, {}
    if len(parts) == 2:
        return 200, trakt(kind, row), {}
    if parts[2] == "translations":
        return 200, [{"title": None, "overview": row[6], "language": "de"}], {}
    return 200, [trakt(kind, other) for other in rows if other is not row][:5], {}


def answer_simkl(method, host, path, query, body, signed):
    if host == "data.simkl.in":
        kind = "show" if "/tv/" in path else "anime" if "/anime/" in path else "movie"
        rows = {"show": SHOWS, "anime": ANIME, "movie": MOVIES}[kind]
        return 200, [simkl(kind, row) for row in rows], {}
    parts = path.split("/")
    if parts[0] in ("movies", "tv", "anime"):
        kind, rows = {"movies": ("movie", MOVIES), "tv": ("show", SHOWS), "anime": ("anime", ANIME)}[parts[0]]
        row = find(rows, int(parts[1]))
        found = simkl(kind, row) | {"ids": {"simkl": row[0], "slug": "demo", **{key: str(value) for key, value in ids(kind, row[0]).items()}}, "runtime": row[4], "year": row[2], "trailers": [{"youtube": "demo", "type": "trailer"}]}
        found.pop("trailer")
        return 200, found | {"users_recommendations": [simkl(kind, other) for other in rows if other is not row][:4]}, {}
    if not signed:
        return 401, {"error": "user_token_required"}, {}
    if path == "sync/playback":
        return 200, paused("simkl"), {}
    if parts[:2] == ["sync", "all-items"]:
        kind = {"movies": "movie", "shows": "show"}.get(parts[2])
        rows = MOVIES if kind == "movie" else SHOWS
        entries = [{"status": "plantowatch", "added_to_watchlist_at": later(-number), kind: simkl(kind, find(rows, number)) | {"ids": {"simkl": number}}} for name, number in sorted(LISTS["simkl"]) if name == kind]
        return 200, {parts[2]: entries} if entries else {}, {}
    if path in ("sync/add-to-list", "sync/history/remove"):
        change("simkl", body, path == "sync/add-to-list")
    if path == "sync/ratings":
        RATINGS.append({"simkl": body})
    if parts[0] == "search":
        term = query.get("q", "").lower()
        return 200, [simkl(kind, row) | {"endpoint_type": name} for kind, name, rows in (("movie", "movies", MOVIES), ("show", "tv", SHOWS), ("anime", "anime", ANIME)) for row in rows if term in row[1].lower()], {}
    return 201, {}, {}


def answer_wetrakr(method, path, query, body, signed):
    parts = path.split("/")
    if (parts[0] == "sync" or query.get("mode") == "following") and not signed:
        return 401, {"message": "No authorized!"}, {}
    if parts[:3] == ["sync", "tracking", "playing"]:
        return 200, paused("wetrakr")[parts[3]], {}
    if parts[:3] == ["sync", "tracking", "planning"]:
        kind, rows = ("movie", MOVIES) if parts[3] == "movies" else ("show", SHOWS)
        return 200, [wetrakr(kind, find(rows, number)) for name, number in sorted(LISTS["wetrakr"]) if name == kind][:int(query.get("limit", 20))], {}
    if parts[0] == "sync":
        if parts[1] == "tracking":
            change("wetrakr", body, not path.endswith("remove"))
        else:
            RATINGS.append({"wetrakr": body})
        return 200, {}, {}
    if parts[0] == "calendar":
        return 200, {"days": {later(24 * n)[:10]: [{"media_id": 5100 + row[0], "season_number": 2, "number": n + 1, "air_datetime": later(3 + 24 * n), "show": {key: value for key, value in wetrakr("show", row).items() if key not in ("id", "type")}}]
                             for n, row in enumerate(SHOWS[:3])}}, {}
    if parts[0] == "search":
        term = query.get("q", "").lower()
        return 200, [wetrakr(kind, row) for kind, rows in (("movie", MOVIES), ("show", SHOWS)) for row in rows if term in row[1].lower()], {}
    if parts[0] == "discover":
        kind, rows = ("movie", MOVIES) if query.get("filter_type") == "movie" else ("show", SHOWS)
        return 200, [wetrakr(kind, row) for row in rows], paged(rows, query)
    kind, rows = ("movie", MOVIES) if parts[0] == "movies" else ("show", SHOWS)
    row = find(rows, int(parts[1]) % 100)
    if row is None:
        return 404, {}, {}
    return 200, wetrakr(kind, row) if len(parts) == 2 else [wetrakr(kind, other) for other in rows if other is not row][:5], {}


CHARACTERS = [
    ("Mika Sato", "佐藤ミカ", "MAIN", "Akane Mori", "__Occupation:__ Swordsman\n__Rank:__ Captain\n__Technique:__ Mist Blade\n\nMika is the youngest captain of the guard. She can turn fog into blades and is feared for her speed. ~!She is the lost princess.!~"),
    ("Ren Kuroda", "黒田レン", "MAIN", "Taro Abe", "Ren grew up in the harbor district. He controls the flames of old lanterns and fights with two short swords."),
    ("Großmutter Ito", None, "SUPPORTING", None, "She runs the tea house and knows everyone in town."),
    ("Der Fährmann", None, "SUPPORTING", "Ken Ono", None),
]


# Ein echter Anime für Bilder mit wirklichen Figuren (demo_server.py --echter-anime). Nur für ihn fragt der nachgespielte Dienst den richtigen.
REAL_ANIME = 154587


def really(address, body=None):
    request = urllib.request.Request(address, json.dumps(body).encode() if body else None, {"Content-Type": "application/json", "User-Agent": "pluuu-player-test"})
    with urllib.request.urlopen(request, timeout=20) as reply:
        return json.load(reply)


def translate(text):
    if not any(word in text for word in ("Mist Blade", "old lanterns", "tea house", "captain of the guard", "harbor district")):
        try:
            return really("https://api.mymemory.translated.net/get?langpair=en%7Cde&q=" + urllib.parse.quote(text))
        except (OSError, ValueError):
            pass
    return {"responseData": {"translatedText": f"Auf Deutsch: {text}"}, "quotaFinished": False}


def characters():
    return {"characters": {"pageInfo": {"hasNextPage": False}, "edges": [
        {"role": role, "node": {"id": 900 + number, "name": {"full": name, "native": native}, "image": {"large": picture("anime", number + 1)}, "description": text, "favourites": 16614 - number * 900},
         "voiceActors": [{"name": {"full": actor}, "languageV2": language, "image": {"large": picture("anime", 5)}} for actor, language in ((voice, "Japanese"), ("Clara Beispiel", "German"))] if voice else []}
        for number, (name, native, role, voice, text) in enumerate(CHARACTERS)]}}


def answer_anilist(body, signed):
    query, variables = body.get("query", ""), body.get("variables") or {}
    if "characters(" in query and variables.get("m") == REAL_ANIME:
        return 200, really("https://graphql.anilist.co", {"query": query, "variables": variables}), {}
    if "characters(" in query:
        return 200, {"data": {"Media": characters()}}, {}
    if "SaveMediaListEntry" in query:
        if "scoreRaw" in query:
            RATINGS.append({"anilist": variables})
        else:
            LISTS["anilist"].add(variables["id"])
        return 200, {"data": {"SaveMediaListEntry": {"id": 1}}}, {}
    if "DeleteMediaListEntry" in query:
        LISTS["anilist"].discard(variables["id"] - 100)
        return 200, {"data": {"DeleteMediaListEntry": {"deleted": True}}}, {}
    if "Viewer" in query:
        return (200, {"data": {"Viewer": {"id": 7}}}, {}) if signed else (401, {}, {})
    if "MediaListCollection" in query:
        entries = [{"status": "PLANNING", "media": anilist(find(ANIME, number))} for number in sorted(LISTS["anilist"])] + [{"status": "CURRENT", "media": anilist(row, True)} for row in ANIME[:2]]
        return 200, {"data": {"MediaListCollection": {"lists": [{"entries": entries}]}}}, {}
    if "recommendations(onList" in query:
        return 200, {"data": {"Page": {"recommendations": [{"media": {"title": {"english": "Turbo Ramen"}}, "mediaRecommendation": anilist(row)} for row in ANIME[2:5]]}}}, {}
    if "mediaListEntry { id status }" in query:
        entry = {"id": 100 + variables["id"], "status": "PLANNING"} if variables["id"] in LISTS["anilist"] else None
        return 200, {"data": {"Media": {"mediaListEntry": entry}}}, {}
    if "Media(id:" in query:
        row = find(ANIME, variables["id"])
        return 200, {"data": {"Media": anilist(row) | {"recommendations": {"nodes": [{"mediaRecommendation": anilist(other)} for other in ANIME if other is not row]}}}}, {}
    term = (variables.get("t") or "").lower()
    names = re.findall(r"(\w+):\s*Page\(", query) or ["Page"]
    rows = {name: [row for row in ANIME if term in row[1].lower() and (name != "filme" or row[5] is None)] for name in names}
    return 200, {"data": {name: {"pageInfo": {"hasNextPage": variables.get("p", 1) == 1 and not term}, "media": [anilist(row) for row in found]} for name, found in rows.items()}}, {}


def handle(server, method):
    """Beantwortet eine Anfrage des Beispielservers unter /tracker/."""
    path, _, query = server.path.partition("?")
    _, _, host, *rest = path.split("/")
    length = int(server.headers.get("Content-Length") or 0)
    data = server.rfile.read(length) if length else b""
    # Die Liederkennung schickt eine Tondatei, die muss hier niemand lesen.
    raw = "" if "multipart" in (server.headers.get("Content-Type") or "") else data.decode()
    form = "x-www-form-urlencoded" in (server.headers.get("Content-Type") or "")
    body = {key: values[0] for key, values in parse_qs(raw).items()} if form else json.loads(raw or "{}")
    status, value, headers = answer(method, host, unquote("/".join(rest)), query, body, "demo-tracker" in (server.headers.get("Authorization") or ""))
    data = json.dumps(value, ensure_ascii=False).encode()
    server.send_response(status)
    server.send_header("Content-Type", "application/json")
    server.send_header("Content-Length", str(len(data)))
    for name, text in headers.items():
        server.send_header(name, text)
    server.end_headers()
    server.wfile.write(data)
