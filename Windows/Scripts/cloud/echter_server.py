"""Richtet einen echten Jellyfin-Server für Prüfungen ein und spielt daneben zwei weitere Geräte: einen Freund in der Watch Party und einen Fernseher, der sich
steuern lässt. Nur Standardbibliothek. Läuft bei GitHub, nie gegen den Server des Nutzers.

    python echter_server.py --jellyfin http://127.0.0.1:8096 --medien ORDNER --videos ORDNER [--adresse 127.0.0.1]

Danach nimmt http://127.0.0.1:8099 Befehle an, zum Beispiel /stand, /party/beitreten?code=K7M2P, /party/pause, /fern/spiele?name=Salzwind&sekunden=30.
"""
import argparse, base64, datetime, json, os, re, shutil, socket, struct, threading, time, traceback, urllib.error, urllib.parse, urllib.request, zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

parser = argparse.ArgumentParser()
parser.add_argument("--jellyfin", default="http://127.0.0.1:8096")
parser.add_argument("--medien", required=True, help="Leerer Ordner für die Mediathek, so wie ihn auch Jellyfin sieht")
parser.add_argument("--videos", required=True, help="Ordner mit film.mkv und sender.ts")
parser.add_argument("--adresse", default="127.0.0.1", help="Unter dieser Adresse erreichen Jellyfin und die App die Sender")
parser.add_argument("--port", type=int, default=8099)
options = parser.parse_args()

TICKS = 10_000_000
PASSWORD = "test"
MOVIES = ["Salzwind (2024)", "Neonregen (2026)", "Das Uhrwerk (2021)"]
SERIES = "Hafenviertel (2025)"
CHANNELS = ["Nordfunk 1", "Kanal Blau", "Kino Eins"]
SHOWS = ["Abendnachrichten", "Küstenwache Ost", "Pluuu und die Sterne", "Unter dem Eis", "Klaviernacht"]
utc = datetime.timezone.utc


def moment(text):
    return datetime.datetime.fromisoformat(text[:26].rstrip("Z") + "+00:00")


def written(time):
    return time.strftime("%Y-%m-%dT%H:%M:%S.%f") + "0Z"


class Device:
    """Ein Gerät, das am Server angemeldet ist."""

    client, version = "Pruefung", "1"

    def __init__(self, name, user=None):
        self.name, self.token, self.user_id, self.log, self.lock = name, None, None, [], threading.Lock()
        if user:
            self.sign_in(user)

    def header(self):
        token = f', Token="{self.token}"' if self.token else ""
        return f'MediaBrowser Client="{self.client}", Device="{urllib.parse.quote(self.name)}", DeviceId="pruefung-{zlib.crc32(self.name.encode())}", Version="{self.version}"{token}'

    def ask(self, method, path, body=None, **query):
        address = options.jellyfin + path + ("?" + urllib.parse.urlencode(query, doseq=True) if query else "")
        data = None if body is None else json.dumps(body).encode()
        request = urllib.request.Request(address, data, {"Authorization": self.header(), "Content-Type": "application/json", "Accept": "application/json"}, method=method)
        if method == "POST" and data is None:
            request.data = b""
        with urllib.request.urlopen(request, timeout=30) as response:
            text = response.read()
        return json.loads(text) if text else None

    def sign_in(self, user):
        answer = self.ask("POST", "/Users/AuthenticateByName", {"Username": user, "Pw": PASSWORD})
        self.token, self.user_id = answer["AccessToken"], answer["User"]["Id"]

    def note(self, kind, **what):
        with self.lock:
            self.log.append({"Art": kind, "Zeit": round(time.time(), 3), **what})

    # Leitung zum Server

    def listen(self, hear):
        host = urllib.parse.urlparse(options.jellyfin)
        self.line = socket.create_connection((host.hostname, host.port or 80), 20)
        key = base64.b64encode(os.urandom(16)).decode()
        self.line.sendall(f"GET /socket HTTP/1.1\r\nHost: {host.netloc}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\nAuthorization: {self.header()}\r\n\r\n".encode())
        self.line.settimeout(None)
        self.stream = self.line.makefile("rb")
        status = self.stream.readline()
        if b" 101 " not in status:
            raise RuntimeError(f"Keine Leitung: {status}")
        while self.stream.readline().strip():
            pass
        threading.Thread(target=self.run, args=(hear,), daemon=True).start()
        threading.Thread(target=self.stay, daemon=True).start()

    def say(self, message, kind=1):
        data, mask = json.dumps(message).encode() if kind == 1 else message, os.urandom(4)
        head = bytes([0x80 | kind]) + (bytes([0x80 | len(data)]) if len(data) < 126 else bytes([0xFE]) + struct.pack(">H", len(data)))
        self.line.sendall(head + mask + bytes(value ^ mask[index % 4] for index, value in enumerate(data)))

    def stay(self):
        while True:
            time.sleep(20)
            try:
                self.say({"MessageType": "KeepAlive"})
            except OSError:
                return

    def run(self, hear):
        text = b""
        try:
            while True:
                first, second = self.stream.read(2)
                size = second & 127
                size = struct.unpack(">H", self.stream.read(2))[0] if size == 126 else struct.unpack(">Q", self.stream.read(8))[0] if size == 127 else size
                part = self.stream.read(size)
                if first & 15 == 9:
                    self.say(part, 10)
                    continue
                if first & 15 == 8:
                    return
                # Alle zwei Minuten schickt der Server von sich aus ein Lebenszeichen. Darin steht kein Text.
                if first & 15 == 10:
                    continue
                text += part
                if first & 128:
                    message, text = json.loads(text), b""
                    try:
                        hear(message["MessageType"], message.get("Data"))
                    except Exception:
                        self.note("Fehler", Text=traceback.format_exc())
        except (ValueError, OSError):
            self.note("Leitung zu")


# Server einrichten

def until(check, seconds, what):
    end = time.time() + seconds
    while time.time() < end:
        try:
            if found := check():
                return found
        except (urllib.error.URLError, OSError, KeyError):
            pass
        time.sleep(1)
    raise RuntimeError(f"Zu lange gewartet: {what}")


def png(color, width=300, height=450):
    row = b"\0" + bytes(color) * width
    part = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(row * height)) + part(b"IEND", b"")


def make_library():
    film = os.path.join(options.videos, "film.mkv")
    for name in MOVIES:
        folder = os.path.join(options.medien, "Filme", name)
        os.makedirs(folder, exist_ok=True)
        shutil.copy(film, os.path.join(folder, name + ".mkv"))
        # Eine zweite Fassung desselben Films, damit es in der Fernbedienung etwas zu wählen gibt.
        if name.startswith("Das Uhrwerk"):
            shutil.copy(film, os.path.join(folder, name + " - Zweite Fassung.mkv"))
        with open(os.path.join(folder, "poster.png"), "wb") as file:
            file.write(png([(zlib.crc32(name.encode()) >> shift) & 255 for shift in (0, 8, 16)]))
    folder = os.path.join(options.medien, "Serien", SERIES, "Season 01")
    os.makedirs(folder, exist_ok=True)
    for number in (1, 2, 3):
        shutil.copy(film, os.path.join(folder, f"Hafenviertel S01E0{number}.mkv"))
    os.makedirs(os.path.join(options.medien, "Aufnahmen"), exist_ok=True)


def guide():
    base = f"http://{options.adresse}:{options.port}"
    text = lambda moment: moment.strftime("%Y%m%d%H%M%S +0000")
    lines = ['<?xml version="1.0" encoding="UTF-8"?>', "<tv>"] + [f'<channel id="s{n}"><display-name>{name}</display-name><icon src="{base}/bild/s{n}.png"/></channel>' for n, name in enumerate(CHANNELS)]
    start = datetime.datetime.now(utc).replace(minute=0, second=0, microsecond=0) - datetime.timedelta(hours=2)
    for n in range(len(CHANNELS)):
        begin, index = start, n
        while begin < start + datetime.timedelta(days=6):
            end = begin + datetime.timedelta(minutes=[60, 45, 90, 30][index % 4])
            lines.append(f'<programme start="{text(begin)}" stop="{text(end)}" channel="s{n}"><title lang="de">{SHOWS[index % 5]}</title><desc lang="de">Eine Sendung zum Ausprobieren.</desc><icon src="{base}/bild/p{index % 5}.png"/></programme>')
            begin, index = end, index + 1
    return "\n".join(lines + ["</tv>"]).encode()


def playlist():
    base = f"http://{options.adresse}:{options.port}"
    return ("#EXTM3U\n" + "".join(f'#EXTINF:-1 tvg-id="s{n}" tvg-chno="{n + 1}" tvg-logo="{base}/bild/s{n}.png",{name}\n{base}/sender/{n}\n' for n, name in enumerate(CHANNELS))).encode()


def set_up():
    nobody = Device("Einrichtung")
    until(lambda: nobody.ask("GET", "/System/Info/Public"), 120, "Jellyfin startet")
    until(lambda: nobody.ask("GET", "/Startup/Configuration") is not None, 60, "Einrichtung")
    nobody.ask("POST", "/Startup/Configuration", {"ServerName": "Pruefung", "UICulture": "de", "MetadataCountryCode": "DE", "PreferredMetadataLanguage": "de"})
    until(lambda: nobody.ask("GET", "/Startup/User"), 60, "Erster Benutzer")
    nobody.ask("POST", "/Startup/User", {"Name": "nela", "Password": PASSWORD})
    nobody.ask("POST", "/Startup/Complete")
    admin = until(lambda: Device("Verwalter", "nela"), 60, "Anmeldung")
    admin.ask("POST", "/Users/New", {"Name": "theo", "Password": PASSWORD})
    make_library()
    # Ohne Abfragen im Internet, damit die Titel so bleiben, wie sie heißen.
    kinds = {"Filme": ("movies", ["Movie"]), "Serien": ("tvshows", ["Series", "Season", "Episode"])}
    for name, (kind, types) in kinds.items():
        admin.ask("POST", "/Library/VirtualFolders", {"LibraryOptions": {"EnableRealtimeMonitor": False, "TypeOptions": [{"Type": entry, "MetadataFetchers": [], "ImageFetchers": []} for entry in types],
                  "PathInfos": [{"Path": os.path.join(options.medien, name)}]}}, name=name, collectionType=kind, refreshLibrary="false")
    admin.ask("POST", "/Library/Refresh")
    settings = admin.ask("GET", "/System/Configuration/livetv")
    settings["RecordingPath"] = os.path.join(options.medien, "Aufnahmen")
    admin.ask("POST", "/System/Configuration/livetv", settings)
    base = f"http://{options.adresse}:{options.port}"
    admin.ask("POST", "/LiveTv/TunerHosts", {"Type": "m3u", "Url": base + "/sender.m3u", "FriendlyName": "Sender", "TunerCount": 0, "AllowHWTranscoding": False, "AllowStreamSharing": True, "IgnoreDts": True})
    admin.ask("POST", "/LiveTv/ListingProviders", {"Type": "xmltv", "Path": base + "/programm.xml", "EnableAllTuners": True})
    task = next(entry for entry in admin.ask("GET", "/ScheduledTasks") if entry["Key"] == "RefreshGuide")
    until(lambda: next(entry for entry in admin.ask("GET", "/ScheduledTasks") if entry["Key"] == "RefreshGuide")["State"] == "Idle", 60, "Programm frei")
    admin.ask("POST", f"/ScheduledTasks/Running/{task['Id']}")
    for attempt in range(6):
        try:
            until(lambda: len(titles(admin)) >= 6, 20, "Mediathek")
            break
        except RuntimeError:
            print("Noch nicht alles da:", [(entry["Type"], entry["Name"]) for entry in titles(admin)], [(entry["Name"], entry["Locations"], entry.get("RefreshStatus")) for entry in admin.ask("GET", "/Library/VirtualFolders")],
                  sum(len(files) for _, _, files in os.walk(options.medien)), "Dateien", flush=True)
            admin.ask("POST", "/Library/Refresh")
    else:
        raise RuntimeError("Die Mediathek bleibt unvollständig")
    # Ohne Datenbank im Internet lässt Jellyfin die Jahreszahl aus dem Ordnernamen im Titel stehen.
    for entry in titles(admin):
        plain = re.sub(r" \(\d{4}\)$", "", entry["Name"])
        if plain != entry["Name"]:
            whole = admin.ask("GET", f"/Items/{entry['Id']}", userId=admin.user_id)
            admin.ask("POST", f"/Items/{entry['Id']}", {**whole, "Name": plain, "SortName": plain, "ForcedSortName": plain})
    until(lambda: not any(entry["Name"].endswith(")") for entry in titles(admin)), 30, "Titel ohne Jahr")
    until(lambda: admin.ask("GET", "/LiveTv/Channels")["TotalRecordCount"] >= 3, 90, "Sender")
    until(lambda: admin.ask("GET", "/LiveTv/Programs", limit=5)["Items"], 90, "Programm")
    return admin


def titles(admin):
    return admin.ask("GET", "/Items", userId=admin.user_id, recursive="true", includeItemTypes="Movie,Episode")["Items"]


class Friend(Device):
    """Schaut in der Watch Party mit, ohne Bild, aber mit derselben Absprache wie ein echter Player."""

    group = entry = running = None
    seconds, slow = 0.0, 0.0

    def start(self):
        self.listen(self.hear)
        self.offset = 0.0
        return self

    def hear(self, kind, data):
        if kind == "SyncPlayGroupUpdate":
            self.note("Gruppe", Typ=data["Type"], Daten=data.get("Data"))
            if data["Type"] == "GroupJoined":
                self.group = data["Data"]
            if data["Type"] == "PlayQueue" and data["Data"]["Playlist"]:
                queue = data["Data"]
                self.entry, self.running, self.seconds = queue["Playlist"][queue["PlayingItemIndex"]], None, queue["StartPositionTicks"] / TICKS
                threading.Timer(0.3 + self.slow, self.ready).start()
        if kind == "SyncPlayCommand":
            self.note("Befehl", Befehl=data["Command"], Sekunden=(data["PositionTicks"] or 0) / TICKS, Wann=data["When"])
            self.seconds = (data["PositionTicks"] or 0) / TICKS
            self.running = moment(data["When"]) if data["Command"] == "Unpause" else None
            if data["Command"] == "Seek":
                threading.Timer(0.3 + self.slow, self.ready).start()

    def ready(self):
        self.ask("POST", "/SyncPlay/Ready", {"When": written(datetime.datetime.now(utc)), "PositionTicks": int(self.seconds * TICKS), "IsPlaying": False, "PlaylistItemId": self.entry["PlaylistItemId"]})

    def position(self):
        return self.seconds + max((datetime.datetime.now(utc) - self.running).total_seconds(), 0) if self.running else self.seconds


class Screen(Device):
    """Ein Fernseher mit Pluuu Player, der sich steuern lässt, seinen Stand meldet und auf Nachfrage erzählt, was bei ihm läuft."""

    client, version = "Pluuu Fernseher", "0.20.0"
    item, source, seconds, since, volume = None, None, 0.0, None, 50
    choices = {"tonspur": "0", "untertitel": "-1", "qualitaet": "Original", "ton": "Automatic", "hochskalieren": "off"}

    def tell(self, device):
        """Dieselbe Meldung schickt sonst die App, siehe RemoteReport."""
        if not self.item:
            return
        def tracks(kind, names):
            return [{"id": key, "name": name, "isOn": key == self.choices[kind]} for key, name in names]
        report = {
            "device": f"pruefung-{zlib.crc32(self.name.encode())}", "item": self.item, "labels": ["4K", "Dolby Vision", "Blu-ray Remux", "TrueHD Atmos 7.1", "Lossless", "62 MBit/s"],
            "picture": "3840 × 2160 · HEVC · Dolby Vision · 23,976 Bilder/s", "sound": "TrueHD Atmos 7.1 → PCM 7.1 · vom Gerät umgewandelt", "file": "Blu-ray Remux · MKV · 62 MBit/s im Schnitt",
            "way": "Original, direkt" if self.choices["qualitaet"] == "Original" else "Vom Server umgewandelt", "quality": self.choices["qualitaet"], "layout": self.choices["ton"], "chapters": [],
            "audio": tracks("tonspur", [("0", "Deutsch · TrueHD Atmos · 7.1 · Lossless"), ("1", "Englisch · DTS-HD MA · 5.1 · Lossless"), ("2", "Japanisch · Dolby Digital · 5.1")]),
            "subtitles": tracks("untertitel", [("-1", "Aus"), ("0", "Deutsch · Erzwungen"), ("1", "Englisch")]),
            "upscaling": tracks("hochskalieren", [("off", "Aus"), ("lowResolution", "Bis 720p"), ("anime", "Anime"), ("sharp", "Filme und Serien, scharf")]), "upscalingStatus": "Das Bild ist schon so groß wie der Fernseher.",
        }
        asker = next((entry for entry in self.ask("GET", "/Sessions") if entry.get("DeviceId") == device), None)
        if asker:
            self.ask("POST", f"/Sessions/{asker['Id']}/Command", {"Name": "DisplayMessage", "Arguments": {"Header": "pluuu-antwort", "Text": json.dumps(report), "TimeoutMs": "1000"}})

    def start(self):
        self.listen(self.hear)
        self.ask("POST", "/Sessions/Capabilities/Full", {"PlayableMediaTypes": ["Video"], "SupportsMediaControl": True, "SupportedCommands": ["MoveUp", "MoveDown", "MoveLeft", "MoveRight", "Select", "Back", "GoHome", "SetVolume", "ToggleMute", "ChannelUp", "ChannelDown", "SetAudioStreamIndex", "SetSubtitleStreamIndex", "DisplayMessage"]})
        threading.Thread(target=self.keep, daemon=True).start()
        return self

    def now(self):
        return self.seconds + (time.time() - self.since if self.since else 0)

    def report(self, way="/Progress"):
        if self.item:
            self.ask("POST", "/Sessions/Playing" + way, {"ItemId": self.item, "MediaSourceId": self.source or self.item, "PositionTicks": int(self.now() * TICKS), "IsPaused": self.since is None, "CanSeek": True, "VolumeLevel": self.volume, "PlayMethod": "DirectPlay"})

    def keep(self):
        while True:
            time.sleep(5)
            try:
                self.report()
            except OSError:
                pass

    def hear(self, kind, data):
        if kind == "Play":
            self.note("Play", Titel=data["ItemIds"], Sekunden=(data.get("StartPositionTicks") or 0) / TICKS, Quelle=data.get("MediaSourceId"))
            self.item, self.source, self.seconds, self.since = data["ItemIds"][0], data.get("MediaSourceId"), (data.get("StartPositionTicks") or 0) / TICKS, time.time()
            self.report("")
        elif kind == "Playstate":
            command = data["Command"]
            self.note("Playstate", Befehl=command, Sekunden=(data.get("SeekPositionTicks") or 0) / TICKS)
            if command in ("PlayPause", "Pause", "Unpause"):
                stops = command == "Pause" or command == "PlayPause" and self.since is not None
                self.seconds, self.since = self.now(), None if stops else time.time()
            if command == "Seek":
                self.seconds, self.since = data["SeekPositionTicks"] / TICKS, self.since and time.time()
            self.report("/Stopped" if command == "Stop" else "/Progress")
            if command == "Stop":
                self.item = None
        elif kind == "GeneralCommand" and (data.get("Arguments") or {}).get("Header") == "pluuu-befehl":
            what, value = data["Arguments"]["Text"].split("=", 1)
            if what == "frage":
                return self.tell(value)
            self.choices = {**self.choices, what: value}
            self.note("Pluuu", Befehl=what, Wert=value)
        elif kind == "GeneralCommand":
            self.note("Allgemein", Befehl=data["Name"], Angaben=data.get("Arguments"))
            if data["Name"] == "SetVolume":
                self.volume = int(data["Arguments"]["Volume"])
                self.report()


class Control(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def reply(self, value, kind="application/json"):
        data = value if isinstance(value, bytes) else json.dumps(value, ensure_ascii=False).encode()
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def stream(self):
        """Endloser Sender in Echtzeit."""
        with open(os.path.join(options.videos, "sender.ts"), "rb") as file:
            film = file.read()
        rate = len(film) / 120
        self.send_response(200)
        self.send_header("Content-Type", "video/mp2t")
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True
        # Die ersten Sekunden schnell, wie bei echten Anbietern, danach im Takt.
        sent, started, size = 0, time.time() - 4, 188 * 200
        try:
            while True:
                place = sent % len(film)
                part = film[place:place + size]
                self.wfile.write(part if len(part) == size else part + film[:size - len(part)])
                sent += size
                ahead = sent / rate - (time.time() - started)
                if ahead > 0:
                    time.sleep(ahead)
        except OSError:
            pass

    def do_HEAD(self):
        self.send_response(200)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        query = {key: values[0] for key, values in urllib.parse.parse_qs(url.query).items()}
        parts = url.path.strip("/").split("/")
        if parts[0] == "sender.m3u":
            return self.reply(playlist(), "audio/x-mpegurl")
        if parts[0] == "programm.xml":
            return self.reply(guide(), "application/xml")
        if parts[0] == "bild":
            seed = zlib.crc32(parts[1].encode())
            return self.reply(png([seed & 255, seed >> 8 & 255, seed >> 16 & 255], *((300, 160) if parts[1][0] == "s" else (300, 450))), "image/png")
        if parts[0] == "sender":
            return self.stream()
        try:
            self.reply(answer(parts, query))
        except Exception as error:
            text = error.read().decode(errors="replace") if isinstance(error, urllib.error.HTTPError) else ""
            self.reply({"Fehler": f"{error} {text}"[:800]})


def find(name):
    return next(item for item in titles(admin) if item["Name"].startswith(name))


def app():
    """Die Sitzung der App, die gerade geprüft wird."""
    found = [entry for entry in admin.ask("GET", "/Sessions") if entry.get("Client") == "Pluuu Player"]
    return max(found, key=lambda entry: entry["LastActivityDate"]) if found else {}


def answer(parts, query):
    what = "/".join(parts)
    if what == "bereit":
        return {"Bereit": IS_READY.is_set(), "Fehler": PROBLEM}
    if what == "stand":
        session = app()
        state, playing = session.get("PlayState") or {}, session.get("NowPlayingItem") or {}
        return {"Steuerbar": session.get("SupportsRemoteControl"), "Titel": playing.get("Name"), "Sekunden": (state.get("PositionTicks") or 0) / TICKS, "Pausiert": state.get("IsPaused"), "Laut": state.get("VolumeLevel"),
                "Freund": round(friend.position(), 3), "FreundLaeuft": friend.running is not None}
    if what == "protokoll/freund":
        return friend.log
    if what == "protokoll/fernseher":
        return screen.log
    if what == "party/liste":
        return friend.ask("GET", "/SyncPlay/List")
    if what == "party/eroeffnen":
        friend.ask("POST", "/SyncPlay/New", {"GroupName": "Pluuu " + query["code"]})
        return {"Code": query["code"]}
    if what == "party/beitreten":
        group = next(entry for entry in friend.ask("GET", "/SyncPlay/List") if entry["GroupName"] == "Pluuu " + query["code"])
        friend.ask("POST", "/SyncPlay/Join", {"GroupId": group["GroupId"]})
        return group
    if what == "party/verlassen":
        friend.ask("POST", "/SyncPlay/Leave")
        return {}
    if what == "party/spiele":
        friend.ask("POST", "/SyncPlay/SetNewQueue", {"PlayingQueue": [find(query["name"])["Id"]], "PlayingItemPosition": 0, "StartPositionTicks": int(float(query.get("sekunden", 0)) * TICKS)})
        return {}
    if what in ("party/pause", "party/weiter"):
        friend.ask("POST", "/SyncPlay/" + ("Pause" if what.endswith("pause") else "Unpause"))
        return {}
    if what == "party/springe":
        friend.ask("POST", "/SyncPlay/Seek", {"PositionTicks": int(float(query["sekunden"]) * TICKS)})
        return {}
    if what == "fern/spiele":
        screen.ask("POST", f"/Sessions/{app()['Id']}/Playing", playCommand="PlayNow", itemIds=find(query["name"])["Id"], startPositionTicks=int(float(query.get("sekunden", 0)) * TICKS))
        return {}
    if what == "fern/zustand":
        extra = {"seekPositionTicks": int(float(query["sekunden"]) * TICKS)} if "sekunden" in query else {}
        screen.ask("POST", f"/Sessions/{app()['Id']}/Playing/{query['befehl']}", **extra)
        return {}
    if what == "fern/befehl":
        screen.ask("POST", f"/Sessions/{app()['Id']}/Command", {"Name": query["name"], "Arguments": {key: value for key, value in query.items() if key != "name"}})
        return {}
    if what == "fernseher/stopp":
        screen.report("/Stopped")
        screen.item = None
        return {}
    if what == "aufnahmen":
        return {"Geplant": [{key: entry.get(key) for key in ("Name", "Status", "ChannelName", "StartDate", "EndDate")} for entry in admin.ask("GET", "/LiveTv/Timers")["Items"]],
                "Fertig": [entry["Name"] for entry in admin.ask("GET", "/LiveTv/Recordings", isInProgress="false")["Items"]]}
    raise ValueError("Unbekannt: " + what)


IS_READY, PROBLEM = threading.Event(), None
admin = friend = screen = None
threading.Thread(target=ThreadingHTTPServer(("0.0.0.0", options.port), Control).serve_forever, daemon=True).start()
try:
    admin = set_up()
    friend = Friend("Theos Handy", "theo").start()
    screen = Screen("Wohnzimmer TV", "nela").start()
    IS_READY.set()
    print("Bereit", flush=True)
except Exception as error:
    PROBLEM = f"{error} {error.read().decode(errors='replace') if isinstance(error, urllib.error.HTTPError) else ''}"
    traceback.print_exc()
threading.Event().wait()
