"""Beispielserver für Tests und Screenshots. Spricht so viel Jellyfin, wie die App braucht, mit erfundenen Titeln.

Aufruf: python demo_server.py [--port 8097] [--videos ORDNER]
Anmelden mit beliebigem Namen und dem Passwort "test". Quick Connect bestätigt sich nach ein paar Sekunden selbst.
Im Ordner dürfen film.mkv (1080p), hdr.mkv (4K) und klein.mkv (720p) liegen. Ohne Videos gehen alle Seiten, nur kein Abspielen.
Dazu, wenn vorhanden: dts.mkv (Ton in DTS 5.1, für „Föhnsturm"), sender.ts (läuft auf allen Sendern) und klein.m3u8 mit seinen Stücken (die umgewandelte Fassung).
Live-TV hat nur einen Anschluss: Solange ein Sender offen ist, lässt sich kein zweiter öffnen. „Sport Direkt" lässt sich nie öffnen, „Kinderwelle"
schickt ohne Umwandeln nichts. Unter /sender-offen und /anfragen steht, was die App offen hält und bestellt hat.
Die Inhalte entsprechen App/Shared/Demo/Demo.swift.
"""
import argparse, colorsys, datetime, functools, importlib.util, json, os, re, struct, time, zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlparse

HANGS = {"bis": 0}
TROUBLE = {"weg": "", "status": 503}
parser = argparse.ArgumentParser()
parser.add_argument("--port", type=int, default=8097)
parser.add_argument("--videos", default="")
parser.add_argument("--langsam", type=float, default=0, help="Sekunden, die jede Antwort später kommt")
parser.add_argument("--bremse", type=float, default=0, help="Sekunden Pause nach je 256 KB Video, um eine langsame Leitung nachzustellen")
parser.add_argument("--reihen", type=int, default=0, help="so viele zusätzliche Mediatheken mit je 20 Titeln, wie bei Servern mit vielen Katalogen")
parser.add_argument("--langsame-anmeldung", action="store_true", help="Anmeldungen bei den Trackern brauchen 25 Sekunden, damit der Code zu sehen ist")
parser.add_argument("--echter-anime", action="store_true", help="dazu ein echter Anime, für Bilder mit den wirklichen Figuren von AniList")
parser.add_argument("--wuensche", action="store_true", help="dazu nachgespielt Seerr auf 5055, Radarr auf 7878 und Sonarr auf 8989, Schlüssel \"demo-key\"")
parser.add_argument("--sender", type=int, default=0, help="so viele zusätzliche Sender, wie bei großen Senderlisten")
options = parser.parse_args()
TICKS = 10_000_000
# Die nachgespielten Tracker liegen in der Datei daneben.
def beside(name):
    spec = importlib.util.spec_from_file_location(name, os.path.join(os.path.dirname(os.path.abspath(__file__)), name + ".py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


tracker, wishes = beside("demo_tracker"), beside("demo_wishes")
if options.langsame_anmeldung:
    tracker.WAITS = 25


def title(id, name, year, type="Movie", images=True, **extra):
    item = {"Id": id, "Name": name, "Type": type, "ProductionYear": year, **extra}
    if images:
        item |= {"ImageTags": {"Primary": "1", "Thumb": "1"}, "BackdropImageTags": ["1"]}
    return item


STREAMS = [
    {"Index": 0, "Type": "Video", "Codec": "hevc", "Width": 3840, "Height": 1600, "VideoRangeType": "DOVIWithHDR10Plus"},
    {"Index": 1, "Type": "Audio", "Codec": "truehd", "Profile": "Dolby TrueHD + Dolby Atmos", "Channels": 8, "IsDefault": True, "Language": "ger"},
]
def known(kind, number):
    return {"ProviderIds": {"Tmdb": str((1000 if kind == "Movie" else 2000) + number)}}


PEOPLE = [
    {"Id": "p1", "Name": "Mara Lindqvist", "Role": "Signe", "Type": "Actor", "PrimaryImageTag": "1"},
    {"Id": "p2", "Name": "Jonas Feld", "Role": "Der Techniker", "Type": "Actor"},
    {"Id": "p3", "Name": "Ada Okoro", "Role": "Dr. Hale", "Type": "Actor", "PrimaryImageTag": "1"},
    {"Id": "p4", "Name": "Theo Brandt", "Role": "Stimme im Funk", "Type": "Actor", "PrimaryImageTag": "1"},
]
MOVIES = [
    title("m1", "Nordlicht", 2025, **known("Movie", 1), RunTimeTicks=7920 * TICKS, OfficialRating="FSK-12", CommunityRating=8.1, People=PEOPLE,
          Overview="Eine Funkerin auf einer abgelegenen Polarstation empfängt ein Signal, das es nicht geben dürfte. "
                   "Während der Winter die Station einschließt, muss sie entscheiden, wem sie davon erzählt.",
          UserData={"PlaybackPositionTicks": 2520 * TICKS, "PlayedPercentage": 32}, MediaSources=[{"Id": "s1", "MediaStreams": STREAMS}],
          Chapters=[{"StartPositionTicks": start * TICKS, "Name": name, "ImageTag": "1"} for start, name in ((0, "Vorspann"), (20, "Das Signal"), (45, "Kapitel 3"), (70, "Morgengrauen"))]),
    title("m2", "Der letzte Zug", 2024, RunTimeTicks=90 * TICKS),
    title("m3", "Salzwind", 2023, UserData={"Played": True}, **known("Movie", 2)),
    title("m4", "Neonregen", 2026, **known("Movie", 3), RunTimeTicks=100 * TICKS), title("m5", "Stille Wasser", 2022), title("m6", "Kometenjahr", 2025),
    title("m7", "Das Uhrwerk", 2021), title("m8", "Föhnsturm", 2024),
]
SERIES = [
    title("t1", "Hafenviertel", 2024, "Series", **known("Series", 1), CommunityRating=7.9, OfficialRating="FSK-16", People=PEOPLE[:3],
          Overview="Zwischen Kränen und Containern sucht eine Zöllnerin nach einer verschwundenen Ladung. "
                   "Doch im Hafen schuldet jeder jemandem einen Gefallen."),
    title("t2", "Orbit Neun", 2025, "Series"), title("t3", "Die Kartografin", 2023, "Series"),
    title("t4", "Waldgrenze", 2026, "Series"), title("t5", "Funkstille", 2022, "Series"),
]
ANIME = [title(f"a{n + 1}", name, year, "Series", Genres=["Anime"]) for n, (name, year) in enumerate([
    ("Klingen im Nebel", 2025), ("Sternenpostamt", 2024), ("Mecha Garten", 2026), ("Die letzte Teezeremonie", 2023), ("Fuchsfeuer", 2025), ("Turbo Ramen", 2022)])]
if options.echter_anime:
    ANIME.append(title("a9", "Frieren: Nach dem Ende der Reise", 2023, "Series", Genres=["Anime"], ProviderIds={"AniList": "154587"}))
ANIME_EPISODES = [title(f"z{n + 1}", name, 2025, "Episode", SeriesName="Klingen im Nebel", SeriesId="a1", ParentIndexNumber=1, IndexNumber=n + 1, RunTimeTicks=90 * TICKS) for n, name in enumerate(["Nebelklinge", "Das Nordtor"])]


def anime_versions(id):
    """Wie manche Plugins bei Folgen: Die Seite der Folge nennt alle Quellen, beim Abspielen kommt nur die, die das Plugin selbst nähme."""
    return [{"Id": id + key, "Name": name, "Size": int(size * 1e9), "Protocol": "File", "Container": "mkv", "MediaStreams": []}
            for key, size, name in (("", 1.4, "Nebel WEB\n1080p German AAC"), ("b", 6.8, "Nebel UHD\n2160p HDR10 German DDP5.1 Atmos"), ("c", 0.6, "Nebel OmU\n720p Japanisch"))]


MANY = [title(f"v{n}", f"{word} {n // 24 + 1}", 1980 + n % 45) for n, word in enumerate(
    ["Aurora", "Bernstein", "Chronik", "Dämmerung", "Echo", "Flutlicht", "Gezeiten", "Horizont", "Inselnacht", "Jahrhundert", "Kaleidoskop", "Leuchtfeuer",
     "Mondfahrt", "Nebelhorn", "Ozean", "Polarstern", "Quelle", "Rückkehr", "Sturmflut", "Taucher", "Uferlos", "Vulkan", "Wanderer", "Zenit"] * 40)]


def episode(number, name, played=0, seen=False):
    data = {"PlayedPercentage": played, "PlaybackPositionTicks": int(90 * TICKS * played / 100), "Played": seen}
    return title(f"x{number}", name, 2025, "Episode", SeriesName="Hafenviertel", SeriesId="t1", ParentIndexNumber=1, IndexNumber=number,
                 RunTimeTicks=90 * TICKS, UserData=data, Overview="Eine Lieferung verschwindet, und plötzlich will niemand etwas gesehen haben.")


EPISODES = [episode(n + 1, name, 61 if n == 3 else 0, n < 3) | {"SeasonId": "s1"} for n, name in enumerate(["Flut", "Strandgut", "Lotsen", "Ebbe", "Springtide", "Anker"])]
SECOND = [episode(n + 1, name) | {"Id": f"y{n + 1}", "SeasonId": "s2", "ParentIndexNumber": 2} for n, name in enumerate(["Nebelhorn", "Trockendock", "Heimathafen"])]
ANCESTORS = []
LIBRARIES = [
    title("l1", "Filme", 2025, "CollectionFolder", CollectionType="movies"), title("l2", "Serien", 2025, "CollectionFolder", CollectionType="tvshows"),
    title("l3", "Beliebte Filme", 2025, "CollectionFolder", images=False), title("l4", "Neue Serien", 2025, "CollectionFolder", images=False),
    title("l5", "Familienabend", 2025, "CollectionFolder", images=False),
]
PLAYLISTS = [title("pl1", "Filmabend am Freitag", 2025, "Playlist", MediaType="Video"), title("pl2", "Laufrunde", 2025, "Playlist", MediaType="Audio")]
COLLECTIONS = [title("bs1", "Neon-Sammlung", 2026, "BoxSet"), title("bs2", "Nordlicht-Reihe", 2025, "BoxSet")]
# Zwei Einträge derselben Serie: Der erste kennt alle Folgen, hat aber keine Dateien. Die liegen beim zweiten, dort durchgezählt in einer Staffel.
NARUTO = [title("na", "Naruto", 2002, "Series", Genres=["Anime"], ProviderIds={"Tvdb": "78857"}), title("nb", "Naruto (Dateien)", 2002, "Series", Genres=["Anime"], ProviderIds={"Tvdb": "78857"})]
NARUTO_EPISODES = {
    "na": [title(f"na{n + 1}", f"Folge {n + 1}", 2002, "Episode", SeriesName="Naruto", SeriesId="na", ParentIndexNumber=1 + n // 3, IndexNumber=1 + n % 3) for n in range(6)],
    "nb": [title(f"nb{n + 1}", f"Datei {n + 1}", 2002, "Episode", SeriesName="Naruto (Dateien)", SeriesId="nb", ParentIndexNumber=1, IndexNumber=n + 1, RunTimeTicks=90 * TICKS) for n in range(6)],
}
LIBRARIES += [title(f"r{n}", f"Katalog {n + 1}", 2025, "CollectionFolder", images=False) for n in range(options.reihen)]
VERSIONS = [
    ("a", 24.8, "4K Fassung\nNordlicht.2025.2160p.German.DL.DV.HDR10+.HEVC\n🗣️ 🇩🇪 🇬🇧"), ("b", 11.3, "4K kompakt\nNordlicht.2025.2160p.German.HDR10.HEVC.Atmos\n🗣️ 🇩🇪"),
    ("c", 6.4, "Full HD\nNordlicht.2025.1080p.German.DL.H.264.DTS\n🗣️ 🇩🇪 🇬🇧"), ("d", 2.1, "Für unterwegs\nNordlicht.2025.720p.English.H.264\n🗣️ 🇬🇧"),
]
# Was während einer Prüfung dazukommt: /eintragen?art=tv&tmdb=1399&titel=…&staffel=2&folge=5
ADDED = []
REPORTS = []
GONE = []
FAVORITES = set()
# Intro und Abspann der zweiten Folge, in Sekunden. Zu allen anderen weiß der Server nichts.
SEGMENTS = {"x2": (("Intro", 10, 40), ("Outro", 70, 90)), "y1": (("Intro", 5, 20), ("Outro", 60, 80))}
# Welche Bilder die App geholt hat. So zeigt sich, ob sie mehr lädt, als zu sehen ist.
PICTURES = set()


# Geöffnete Sender und was die App über /PlaybackInfo bestellt hat
OPEN = {}
WANTED = []
SHOWS_ON_TV = ["Abendnachrichten", "Küstenwache Ost", "Salzwind", "Handball: Finale", "Pluuu und die Sterne", "Unter dem Eis", "Klaviernacht", "Wetter", "Spätfilm: Neonregen", "Hafenviertel"]


def has_video(name):
    return bool(options.videos) and os.path.isfile(os.path.join(options.videos, name))


def schedule(channel):
    """Programm eines Senders über zwei Tage, bei jedem Aufruf gleich. „Nachtmusik" hat keins."""
    number = int(channel[1:])
    if number == 6:
        return []
    begin = datetime.datetime.now(datetime.timezone.utc).replace(minute=0, second=0, microsecond=0) - datetime.timedelta(hours=3)
    end, found, index = begin + datetime.timedelta(hours=48), [], number
    while begin < end:
        length = datetime.timedelta(minutes=[30, 45, 90, 60, 15][index % 5])
        text = lambda moment: moment.strftime("%Y-%m-%dT%H:%M:%S.0000000Z")
        found.append({"Id": f"g{number}-{int(begin.timestamp())}", "ChannelId": channel, "Name": SHOWS_ON_TV[index % 10], "StartDate": text(begin), "EndDate": text(begin + length),
                      "Overview": "Eine Sendung zum Ausprobieren, mit einer Beschreibung über zwei Zeilen."})
        begin, index = begin + length, index + 1
    return found


def program(id, name, start, minutes):
    begin = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(minutes=start)
    text = lambda moment: moment.strftime("%Y-%m-%dT%H:%M:%S.0000000Z")
    return {"Id": id, "Name": name, "StartDate": text(begin), "EndDate": text(begin + datetime.timedelta(minutes=minutes))}


def channels():
    names = ["Nordfunk 1", "Kanal Blau", "Kino Eins", "Sport Direkt", "Kinderwelle", "Doku Plus", "Nachtmusik"]
    shows = ["Abendnachrichten", "Küstenwache Ost", "Salzwind", "Handball: Finale", "Pluuu und die Sterne", "Unter dem Eis", "Klaviernacht"]
    found = [title(f"c{n}", name, 2026, "TvChannel", images=False, ChannelNumber=str(n + 1), UserData={"IsFavorite": n in (0, 5)}, CurrentProgram=program(f"g{n}", shows[n], -12 - n * 7, 60 + n * 10))
             for n, name in enumerate(names)]
    return found + [title(f"c{100 + n}", f"Sender {101 + n}", 2026, "TvChannel", images=False, ChannelNumber=str(101 + n)) for n in range(options.sender)]


@functools.lru_cache(200)
def picture(id, width, height):
    """Farbverlauf statt Filmplakat. Die Farbe hängt am Titel und bleibt deshalb immer gleich."""
    # Der goldene Schnitt gibt benachbarten Titeln deutlich verschiedene Farben.
    hue = functools.reduce(lambda value, letter: value * 31 + ord(letter), id, 0) * 0.618034 % 1
    first, last = colorsys.hsv_to_rgb(hue, 0.55, 0.75), colorsys.hsv_to_rgb((hue + 0.12) % 1, 0.8, 0.25)
    ramp = [bytes(int(255 * (a + (b - a) * step / 511)) for a, b in zip(first, last)) for step in range(512)]
    rows = []
    for y in range(height):
        rows.append(b"\0" + b"".join(ramp[int((x / width + y / height) / 2 * 511)] for x in range(width)))
    chunk = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(b"".join(rows), 3)) + chunk(b"IEND", b"")


SUBTITLE = "".join(f"{n + 1}\n00:{n * 4 // 60:02}:{n * 4 % 60:02},500 --> 00:{(n * 4 + 3) // 60:02}:{(n * 4 + 3) % 60:02},800\nUntertitel Nummer {n + 1} mit Umlauten: äöüß\n\n" for n in range(22))


class Server(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def reply(self, value, status=200, kind="application/json"):
        data = value if isinstance(value, bytes) else json.dumps(value, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def page(self, items, query=None):
        start, limit = (int((query or {}).get(name, [default])[0]) for name, default in (("startIndex", 0), ("limit", 9999)))
        self.reply({"Items": items[start:start + limit], "TotalRecordCount": len(items)})

    def body(self):
        length = int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(length) or "{}") if length else {}

    def video(self, name):
        time.sleep(max(0, HANGS["bis"] - time.time()))
        path = os.path.join(options.videos, name)
        if not options.videos or not os.path.isfile(path) or name in GONE:
            return self.reply({}, 404)
        size = os.path.getsize(path)
        match = re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range") or "")
        start = int(match[1]) if match else 0
        end = min(int(match[2]), size - 1) if match and match[2] else size - 1
        if start >= size:
            self.send_response(416)
            self.send_header("Content-Range", f"bytes */{size}")
            self.send_header("Content-Length", "0")
            return self.end_headers()
        self.send_response(206 if match else 200)
        self.send_header("Content-Type", "video/x-matroska")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("ETag", f'"{size}"')
        self.send_header("Content-Length", str(end - start + 1))
        if match:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.end_headers()
        with open(path, "rb") as file:
            file.seek(start)
            left = end - start + 1
            try:
                while left > 0 and (data := file.read(min(1 << 18, left))):
                    if name in GONE:
                        raise ConnectionError
                    self.wfile.write(data)
                    left -= len(data)
                    time.sleep(options.bremse)
            except (ConnectionError, OSError):
                self.close_connection = True

    def channel(self, name):
        """Schickt den Sender in Echtzeit, wie ein echter."""
        path = os.path.join(options.videos, name)
        size, step = os.path.getsize(path), 32 * 1024
        self.send_response(200)
        self.send_header("Content-Type", "video/mp2t")
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True
        # Der Film im Ordner dauert zwei Minuten. Die ersten Sekunden kommen sofort, der Rest etwas schneller als nötig.
        pause, sent = 120 * step / size * 0.8, 0
        try:
            with open(path, "rb") as file:
                while data := file.read(step):
                    self.wfile.write(data)
                    sent += len(data)
                    if sent > size / 12:
                        time.sleep(pause)
        except (ConnectionError, OSError):
            pass

    def disturbed(self):
        """/stoerung?weg=Episodes&status=503: Alle Wege mit diesem Wort schlagen fehl. „weg=*“ lehnt jede Anmeldung ab, ohne „weg“ ist alles wieder gut."""
        url = urlparse(self.path)
        if url.path == "/stoerung":
            query = parse_qs(url.query)
            TROUBLE.update(weg=query.get("weg", [""])[0], status=int(query.get("status", ["503"])[0]))
            self.reply({})
            return True
        if TROUBLE["weg"] not in ("", "*") and TROUBLE["weg"] in url.path:
            self.reply({}, TROUBLE["status"])
            return True
        return False

    def signed_in(self):
        if TROUBLE["weg"] == "*":
            return False
        return 'Token="demo"' in (self.headers.get("Authorization") or "")

    def do_POST(self):
        if self.path.startswith("/tracker/"):
            return tracker.handle(self, "POST")
        url, data = urlparse(self.path), self.body()
        path = url.path.strip("/")
        if self.disturbed():
            return
        self.mark(True)
        if path == "Users/AuthenticateByName":
            if data.get("Pw") != "test":
                return self.reply({}, 401)
            return self.reply({"User": {"Id": "demo", "Name": data["Username"]}, "AccessToken": "demo"})
        if path == "Users/AuthenticateWithQuickConnect":
            return self.reply({"User": {"Id": "demo", "Name": "Demo"}, "AccessToken": "demo"})
        if path == "QuickConnect/Initiate":
            return self.reply({"Secret": str(time.time()), "Code": "482913", "Authenticated": False})
        if not self.signed_in():
            return self.reply({}, 401)
        if "RemoteSearch" in path:
            WANTED.append({"Untertitel geladen": path.split("/")[-1]})
            return self.reply({}, 204)
        if path.endswith("/PlaybackInfo"):
            id = path.split("/")[1]
            if id.startswith("na"):
                return self.reply({"PlaySessionId": "p", "MediaSources": []})
            # Wer eine Quelle nennt, bekommt wie bei Jellyfin nur diese zurück.
            named = data.get("MediaSourceId")
            isDirect = data.get("EnableDirectPlay", True)
            profile = data.get("DeviceProfile") or {}
            WANTED.append({"Id": id, "Direkt": isDirect, "Bitrate": data.get("MaxStreamingBitrate"), "Umwandeln": ((profile.get("TranscodingProfiles") or [{}])[0]).get("Container"),
                           "Ton": ((profile.get("DirectPlayProfiles") or [{}])[0]).get("AudioCodec", "")})
            converted = {"TranscodingUrl": f"/videos/{id}/master.m3u8?PlaySessionId=p"} if has_video("klein.m3u8") and not isDirect else {}
            if id.startswith("c"):
                if OPEN or id == "c3":
                    return self.reply({"message": "M3U simultaneous stream limit has been reached."}, 500)
                OPEN[f"live-{id}-{len(WANTED)}"] = id
                source = {"Id": id, "Name": "Sender", "Protocol": "File", "LiveStreamId": list(OPEN)[-1], "IsInfiniteStream": True, "MediaStreams": [], **converted}
                return self.reply({"PlaySessionId": "p", "MediaSources": [source]})
            subtitle = {"Index": 9, "Type": "Subtitle", "Codec": "subrip", "Language": "ger", "Title": "Deutsch", "IsExternal": True,
                        "DeliveryUrl": f"/Videos/{id}/untertitel/Stream.srt"}
            if id == "m1":
                return self.reply({"PlaySessionId": "p", "MediaSources": [
                    {"Id": key, "Name": name, "Size": int(size * 1e9), "Protocol": "File", "SupportsDirectPlay": isDirect, "RunTimeTicks": 90 * TICKS,
                     "MediaStreams": [subtitle], **converted} for key, size, name in VERSIONS if not named or key == named]})
            if id in ("z1", "z2"):
                # Ohne Angabe kommt nur die Quelle, die das Plugin selbst nähme.
                found = [source for source in anime_versions(id) if source["Id"] == (named or id)]
                return self.reply({"PlaySessionId": "p", "MediaSources": [source | {"SupportsDirectPlay": isDirect, "RunTimeTicks": 90 * TICKS, **converted} for source in found]})
            if id == "m8" and has_video("dts.mkv"):
                return self.reply({"PlaySessionId": "p", "MediaSources": [{"Id": "dts", "Name": "1080p German DTS", "Protocol": "File", "SupportsDirectPlay": isDirect, "Container": "mkv", "RunTimeTicks": 90 * TICKS, **converted,
                    "MediaStreams": [{"Index": 0, "Type": "Video", "Codec": "h264", "Width": 1920, "Height": 1080}, {"Index": 1, "Type": "Audio", "Codec": "dts", "Channels": 6, "Language": "ger"}]}]})
            if id == "m6" and has_video("scheibe.m2ts"):
                return self.reply({"PlaySessionId": "p", "MediaSources": [{"Id": "scheibe", "Name": "Kometenjahr", "Path": "/filme/Kometenjahr/BDMV/STREAM/00001.m2ts", "Protocol": "File", "SupportsDirectPlay": isDirect, "Container": "m2ts", "RunTimeTicks": 90 * TICKS, **converted,
                    "MediaStreams": [{"Index": 0, "Type": "Video", "Codec": "h264", "Width": 1280, "Height": 720}, {"Index": 1, "Type": "Audio", "Codec": "ac3", "Channels": 6, "Language": "ger"}]}]})
            if id == "m5" and has_video("gross.ts"):
                # Ein Film, der nicht in den Arbeitsspeicher passt, wie eine Blu-ray in 4K.
                return self.reply({"PlaySessionId": "p", "MediaSources": [{"Id": "gross", "Name": "4K Remux", "Size": os.path.getsize(os.path.join(options.videos, "gross.ts")), "Protocol": "File", "SupportsDirectPlay": isDirect,
                    "Container": "ts", "RunTimeTicks": 90 * TICKS, **converted, "MediaStreams": [{"Index": 0, "Type": "Video", "Codec": "h264", "Width": 640, "Height": 360}]}]})
            path = os.path.join(options.videos, "film.mkv")
            size = os.path.getsize(path) if os.path.isfile(path) else 0
            source = {"Id": "s", "Name": "1080p German", "Size": size, "Protocol": "File", "SupportsDirectPlay": isDirect, "Container": "mkv", "RunTimeTicks": 90 * TICKS, **converted,
                      "MediaStreams": [{"Index": 0, "Type": "Video", "Codec": "h264", "Width": 1920, "Height": 1080, "VideoRangeType": "SDR"},
                                       {"Index": 1, "Type": "Audio", "Codec": "ac3", "Channels": 6, "Language": "ger"}, subtitle]}
            return self.reply({"PlaySessionId": "p", "MediaSources": [source]})
        if path == "QuickConnect/Authorize":
            wishes.APPROVED.add(parse_qs(url.query).get("code", [""])[0])
            return self.reply(True)
        if path.startswith("Sessions/"):
            REPORTS.append({"Pfad": path, "Zeit": round(time.time(), 1), **data})
            if path.endswith("Stopped"):
                OPEN.pop(data.get("LiveStreamId"), None)
        if path == "LiveStreams/Close":
            OPEN.pop(parse_qs(url.query).get("liveStreamId", [""])[0], None)
        self.send_response(204)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_DELETE(self):
        self.mark(False)
        self.send_response(204)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def mark(self, is_played):
        """Merkt sich „gesehen“ und Favoriten, wie es ein echter Server tut."""
        parts = urlparse(self.path).path.strip("/").split("/")
        if parts[0] == "UserFavoriteItems":
            (FAVORITES.add if is_played else FAVORITES.discard)(parts[1])
            for item in MOVIES + SERIES + ANIME + EPISODES + COLLECTIONS + PLAYLISTS:
                if item["Id"] == parts[1]:
                    item["UserData"] = {**item.get("UserData", {}), "IsFavorite": is_played}
        for item in MOVIES + SERIES + ANIME + MANY if parts[0] == "UserPlayedItems" else []:
            if item["Id"] == parts[1]:
                item["UserData"] = {**item.get("UserData", {}), "Played": is_played}
        # Eine Serie oder Staffel gilt für alle ihre Folgen.
        for item in EPISODES + SECOND if parts[0] == "UserPlayedItems" else []:
            if parts[1] in (item["Id"], item["SeasonId"], item["SeriesId"]):
                item["UserData"] = {**item.get("UserData", {}), "Played": is_played, "PlayedPercentage": 0, "PlaybackPositionTicks": 0}

    def do_GET(self):
        time.sleep(options.langsam)
        if self.path.startswith("/tracker/") and "image.tmdb.org" not in self.path and "wsrv.nl" not in self.path:
            return tracker.handle(self, "GET")
        if self.disturbed():
            return
        url = urlparse(self.path)
        if url.path == "/haengen":
            # /haengen?sekunden=20: So lange kommt vom Film nichts mehr an.
            HANGS["bis"] = time.time() + float(parse_qs(url.query).get("sekunden", ["20"])[0])
            return self.reply({})
        path, query = unquote(url.path).strip("/"), parse_qs(url.query)
        parts, types = path.split("/"), query.get("includeItemTypes", [])
        # Bilder, die Simkl und WeTrakr bei anderen Anbietern liegen haben
        if path.startswith("tracker/"):
            PICTURES.add((self.path, "Tracker"))
            return self.reply(picture(self.path[-24:], 240, 360), kind="image/png")
        if path == "merkliste":
            return self.reply({"Listen": {name: sorted(map(str, entries)) for name, entries in tracker.LISTS.items()}, "Bewertungen": tracker.RATINGS})
        if path == "bilder":
            return self.reply(len(PICTURES))
        if "Images" in parts:
            PICTURES.add((parts[1], parts[-1]))
            # Plakate der Kataloge sind so groß wie echte. Acht verschiedene reichen, sonst käme der Server nicht hinterher.
            if parts[1].startswith("k"):
                return self.reply(picture(f"k{int(parts[1].split('-')[1]) % 8}", 332, 472), kind="image/png")
            isPoster = parts[-1] == "Primary" and not parts[1].startswith(("x", "y"))
            return self.reply(picture(parts[1] + (parts[-1] if "Chapter" in parts else ""), *((240, 360) if isPoster else (640, 360))), kind="image/png")
        if path == "System/Info/Public":
            return self.reply({"Id": "demo", "ServerName": "Wohnzimmer", "Version": "10.11.0", "ProductName": "Jellyfin Server"})
        if path == "QuickConnect/Enabled":
            return self.reply(True)
        if path == "QuickConnect/Connect":
            secret = query["secret"][0]
            return self.reply({"Secret": secret, "Code": "482913", "Authenticated": time.time() - float(secret) > 25})
        if path == "film-weg":
            # Ab jetzt liefert der Server den großen Film nicht mehr, auch nicht über offene Verbindungen.
            GONE.append("gross.ts")
            return self.reply(True)
        if path == "berichte":
            return self.reply(REPORTS)
        if path == "favoriten":
            return self.reply(sorted(FAVORITES))
        if path == "sender-offen":
            return self.reply(list(OPEN.values()))
        if path == "anfragen":
            return self.reply(WANTED)
        if path == "eintragen":
            wish = {key: values[0] for key, values in query.items()}
            if wish["art"] == "movie":
                ADDED.append(title(f"film-{wish['tmdb']}", wish["titel"], 2024, ProviderIds={"Tmdb": wish["tmdb"]}, RunTimeTicks=90 * TICKS))
            else:
                series = f"serie-{wish['tmdb']}"
                if not any(item["Id"] == series for item in ADDED):
                    ADDED.append(title(series, wish["titel"], 2011, "Series", ProviderIds={"Tmdb": wish["tmdb"]}))
                ADDED.append(title(f"folge-{wish['tmdb']}-{wish['staffel']}-{wish['folge']}", f"Folge {wish['folge']}", 2011, "Episode", SeriesName=wish["titel"], SeriesId=series, ParentIndexNumber=int(wish["staffel"]),
                                   IndexNumber=int(wish["folge"]), RunTimeTicks=90 * TICKS, LocationType="FileSystem"))
            return self.reply({})
        if not self.signed_in():
            return self.reply({}, 401)
        if path.endswith("Stream.srt"):
            return self.reply(SUBTITLE.encode(), kind="application/x-subrip")
        if parts[0] == "videos":
            # Umgewandelte Fassung: Playlist und Stücke liegen fertig im Ordner.
            name = "klein.m3u8" if parts[-1] == "master.m3u8" else os.path.basename(parts[-1])
            if not has_video(name):
                return self.reply({}, 404)
            with open(os.path.join(options.videos, name), "rb") as file:
                return self.reply(file.read(), kind="application/vnd.apple.mpegurl" if name.endswith("m3u8") else "video/mp2t")
        if "Trickplay" in parts:
            WANTED.append({"Vorschau": parts[-1]})
            return self.reply(picture(f"vorschau{parts[1]}{parts[-1]}", 1280, 720), kind="image/png")
        if parts[0] == "Videos" and parts[1].startswith("c"):
            if parts[1] == "c4":
                # Der Anbieter nimmt die Verbindung an und schweigt.
                time.sleep(60)
                return self.reply({}, 504)
            if has_video("sender.ts"):
                return self.channel("sender.ts")
        if parts[0] == "Videos":
            return self.video({"dts": "dts.mkv", "gross": "gross.ts", "scheibe": "scheibe.m2ts", "a": "hdr.mkv", "b": "hdr.mkv", "d": "klein.mkv"}.get(query.get("mediaSourceId", [""])[0], "film.mkv"))
        everything = ADDED + MOVIES + SERIES + ANIME + EPISODES + SECOND + ANIME_EPISODES + COLLECTIONS + PLAYLISTS + NARUTO + NARUTO_EPISODES["na"] + NARUTO_EPISODES["nb"]
        if path == "UserViews":
            return self.page(LIBRARIES)
        if path == "UserItems/Resume":
            return self.page([item for item in [MOVIES[0], EPISODES[3], MOVIES[3]] if not types or item["Type"] in types])
        if path == "Shows/NextUp":
            return self.page([EPISODES[4]] + [title(f"n{n}", name, 2025, "Episode", SeriesName=series, ParentIndexNumber=1, IndexNumber=n + 2)
                                              for n, (name, series) in enumerate([("Andocken", "Orbit Neun"), ("Weiße Flecken", "Die Kartografin")])])
        if path == "Items/Latest":
            if query["parentId"][0].startswith("r"):
                number = int(query["parentId"][0][1:])
                return self.reply([title(f"k{number}-{n}", f"Titel {number + 1}.{n + 1}", 1990 + n) for n in range(20)])
            return self.reply(SERIES if query["parentId"][0] == "l2" else MOVIES if query["parentId"][0] == "l1" else [])
        if path == "Users/Me":
            return self.reply({"Id": "demo", "Policy": {"EnableContentDownloading": True}})
        if path == "Genres":
            return self.page([title(name, name, 2025, "Genre", images=False) for name in ["Abenteuer", "Drama", "Familie", "Komödie", "Krimi", "Science-Fiction"]])
        if path == "Persons":
            wanted = query["searchTerm"][0].lower()
            return self.page([title(id, name, 1990, "Person") for id, name in (("p1", "Nela Brandt"), ("p4", "Theo Nebel")) if wanted in name.lower()])
        if path == "LiveTv/Channels":
            return self.page([{key: value for key, value in item.items() if key != "CurrentProgram"} if query.get("addCurrentProgram") == ["false"] else item for item in channels()], query)
        if path == "LiveTv/Programs":
            after, before = query.get("minEndDate", [""])[0][:19], query.get("maxStartDate", ["9"])[0][:19]
            found = [entry for channel in query.get("channelIds", [""])[0].split(",") if channel for entry in schedule(channel) if entry["EndDate"][:19] >= after and entry["StartDate"][:19] <= before]
            return self.reply({"Items": found[:int(query.get("limit", [99999])[0])]})
        if path == "Items/Suggestions":
            return self.page(SERIES[:3] + MOVIES[-3:])
        if path == "Shows/t1/Seasons":
            return self.page([title(f"s{n}", f"Staffel {n}", 2023 + n, "Season", IndexNumber=n) for n in (1, 2)])
        if path.startswith("Shows/serie-") and path.endswith("/Episodes"):
            return self.page([item for item in ADDED if item.get("SeriesId") == parts[1] and str(item["ParentIndexNumber"]) in query.get("season", [str(item["ParentIndexNumber"])])])
        if path.startswith("Shows/") and path.endswith("/Episodes"):
            if "startItemId" in query:
                index = next((n for n, item in enumerate(EPISODES) if item["Id"] == query["startItemId"][0]), 99)
                return self.page(EPISODES[index:index + 2])
            return self.page(SECOND if query.get("seasonId") == ["s2"] else EPISODES)
        if path.endswith("/Seasons"):
            return self.page([])
        if path.endswith("/LocalTrailers"):
            return self.reply([title("x0", "Trailer 1", 2025, "Trailer")] if parts[1] == "m2" else [])
        if path.endswith("/SpecialFeatures"):
            return self.reply([title("x1", "Hinter den Kulissen", 2025, "Video")] if parts[1] in ("m2", "t1") else [])
        if "RemoteSearch" in parts:
            WANTED.append({"Untertitel": parts[-1]})
            if parts[-1] == "jpn":
                return self.reply({}, 403)
            return self.reply([{"Id": "srt_1", "Name": "Film.2025.German.srt", "ProviderName": "Open Subtitles", "Format": "srt", "DownloadCount": 1204, "IsHashMatch": True},
                               {"Id": "srt_2", "Name": "Film.2025.WEB.srt", "ProviderName": "Open Subtitles", "Format": "srt", "DownloadCount": 80, "HearingImpaired": True}])
        if path.endswith("/Ancestors"):
            ANCESTORS.append(parts[1])
            return self.reply([title("la", "Anime" if parts[1] in [item["Id"] for item in ANIME] else "Serien", 2025, "CollectionFolder")])
        if path.endswith("/Similar"):
            return self.page(MOVIES[3:])
        if path.endswith("/RemoteImages"):
            # Der freie Film "Sintel" als Beispiel für eine öffentliche Poster-Adresse
            address = "https://image.tmdb.org/t/p/{}/" + "4BMG9hk9NvSBeQvC82sVmVRK140.jpg"
            return self.reply({"Images": [{"ProviderName": "TheMovieDb", "Url": address.format("original"), "ThumbnailUrl": address.format("w500")}]})
        if parts[0] == "MediaSegments":
            found = [{"Id": f"{parts[1]}-{kind}", "ItemId": parts[1], "Type": kind, "StartTicks": start * TICKS, "EndTicks": end * TICKS} for kind, start, end in SEGMENTS.get(parts[1], ())]
            return self.reply({"Items": found, "TotalRecordCount": len(found), "StartIndex": 0})
        if path == "Items/Filters":
            return self.reply({"Genres": ["Drama", "Krimi", "Science-Fiction"], "Tags": [], "OfficialRatings": ["FSK-12", "FSK-16", "FSK-6"], "Years": [2026, 2025, 2024, 2023, 2022, 2021, 2012, 1998]})
        if len(parts) == 2 and parts[0] == "Items":
            found = [item for item in everything + channels() + MANY if item["Id"] == parts[1]]
            # Manche Server tragen gar kein Genre ein. Dann verrät nur die Mediathek den Anime.
            if parts[1] == "a1":
                found = [{name: value for name, value in item.items() if name != "Genres"} for item in found]
            if parts[1] == "m1":
                found = [found[0] | {"MediaSources": [found[0]["MediaSources"][0] | {"Id": key, "Name": name, "Size": int(size * 1e9)} | ({} if key == "a" else {"MediaStreams": []}) for key, size, name in VERSIONS]}]
            if parts[1] in ("z1", "z2"):
                found = [found[0] | {"MediaSources": anime_versions(parts[1])}]
            if found and found[0]["Type"] in ("Movie", "Series", "Episode"):
                # Alle zwei Sekunden ein Vorschaubild, je 16 in einem großen Bild. Dazu ein Trailer im Internet.
                sources = [source["Id"] for source in found[0].get("MediaSources") or []] or ["s"]
                preview = {"320": {"Width": 320, "Height": 180, "TileWidth": 4, "TileHeight": 4, "ThumbnailCount": 60, "Interval": 2000, "Bandwidth": 1000}}
                found = [found[0] | {"Trickplay": {id: preview for id in sources}, "RemoteTrailers": [{"Url": "https://www.youtube.com/watch?v=demo", "Name": "Trailer"}]}]
            return self.reply(found[0] if found else {}, 200 if found else 404)
        if parts[0] == "Playlists" and parts[-1] == "Items":
            return self.page([MOVIES[1], MOVIES[4], MOVIES[0]], query)
        if path == "Items":
            if types == ["Movie,Series"]:
                # So fragt die Servererweiterung den Bestand ab.
                return self.page([item for item in ADDED + MOVIES + SERIES if item["Type"] == {"l1": "Movie", "l2": "Series"}.get(query.get("parentId", [""])[0])], query)
            if types in (["Playlist"], ["BoxSet"]):
                found = PLAYLISTS if types == ["Playlist"] else COLLECTIONS
                return self.page([item for item in found if query.get("searchTerm", [""])[0].lower() in item["Name"].lower()], query)
            if query.get("parentId") in (["bs1"], ["bs2"]):
                return self.page([MOVIES[3], MOVIES[0]], query)
            if query.get("parentId", [""])[0] in NARUTO_EPISODES:
                return self.page(NARUTO_EPISODES[query["parentId"][0]], query)
            chosen = {key: query[key] for key in ("filters", "years", "officialRatings") if key in query}
            if chosen and "ids" not in query:
                WANTED.append({"Filter": chosen})
                tests = {"IsFavorite": lambda state: state.get("IsFavorite"), "IsPlayed": lambda state: state.get("Played"), "IsUnplayed": lambda state: not state.get("Played"),
                         "IsResumable": lambda state: state.get("PlaybackPositionTicks")}
                found = [item for item in MOVIES + SERIES + ANIME + EPISODES if item["Type"] in types and all(tests[name](item.get("UserData", {})) for name in chosen.get("filters", []))
                         and ("years" not in chosen or str(item["ProductionYear"]) in chosen["years"]) and ("officialRatings" not in chosen or item.get("OfficialRating") in chosen["officialRatings"])]
                return self.page(found, query)
            if "ids" in query:
                wanted = query["ids"][0].split(",")
                return self.page([item for item in everything + MANY if item["Id"] in wanted])
            if "searchTerm" in query:
                wanted = query["searchTerm"][0].lower()
                return self.page([item for item in everything + MANY if wanted in item["Name"].lower() and item["Type"] in types], query)
            if "personIds" in query:
                return self.page([MOVIES[0], SERIES[0], MOVIES[5]])
            if query.get("genres") == ["Anime"]:
                return self.page(ANIME, query)
            if "tags" in query:
                return self.page([])
            parent = query.get("parentId", [""])[0]
            if parent == "l4" or types == ["Series"]:
                return self.page(SERIES + ANIME if not parent else SERIES, query)
            if query.get("sortBy") == ["Random"]:
                # Rückwärts, damit eine Prüfung die Reihenfolge kennt.
                return self.page([item for item in reversed((EPISODES + SECOND) if parent == "t1" else MOVIES) if item["Type"] in types], query)
            if types == ["Episode"]:
                return self.page(ANIME_EPISODES if parent == "a1" else [])
            return self.page(MOVIES + (MANY if not parent or parent == "l1" else []), query)
        self.reply({}, 404)


if __name__ == "__main__":
    if options.wuensche:
        wishes.start(tracker)
    print(f"Beispielserver: http://127.0.0.1:{options.port}", flush=True)
    ThreadingHTTPServer(("127.0.0.1", options.port), Server).serve_forever()
