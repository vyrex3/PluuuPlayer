"""Geht die App im Handy-Emulator einmal durch. Erwartet den Beispielserver auf Port 8097 mit Testfilmen."""
import json
import sys
import time
import urllib.request

from geraet import PACKAGE, Device, adb, shell

d = Device(sys.argv[1])
adb("reverse", "tcp:8097", "tcp:8097")
shell(f"pm grant {PACKAGE} android.permission.POST_NOTIFICATIONS", check=False)
width, height = d.size()


def reports():
    return json.load(urllib.request.urlopen("http://127.0.0.1:8097/berichte"))


def up(times=1):
    for _ in range(times):
        d.swipe(width // 2, height * 3 // 4, width // 2, height // 4)


def login():
    d.start()
    d.find("Verbinden", 60)
    d.shot("01 Anmeldung")
    d.type(0, "127.0.0.1:8097")
    d.key("ENTER")
    d.find("Benutzername", 30)
    d.find("482913", 20)
    d.type(0, "Demo")
    # Das zweite Feld liegt unter der Tastatur, die Eingabetaste springt hinein.
    d.key("ENTER")
    try:
        d.write("test")
        d.shot("02 Passwort")
        d.key("ENTER")
    except AssertionError:
        # Nach einer halben Minute bestätigt der Beispielserver Quick Connect von selbst. Auf einem trägen Rechner ist das schneller als das Tippen.
        d.find("Mediathek", 5)
    d.find("Mediathek", 40)


def home():
    d.find("Weiter geht's!", 40)
    time.sleep(3)
    d.shot("03 Start")
    up()
    d.shot("04 Start unten")


def library():
    d.tap("Mediathek")
    d.find("Am besten bewertet", 30)
    time.sleep(2)
    d.shot("05 Filme")
    up(2)
    d.find("Alle Filme")
    d.tap("Anime")
    d.find("Klingen im Nebel")
    # Die Kategorien liegen in einer Reihe, „Ordner“ ganz rechts.
    row = d.find("Anime")["y"]
    d.swipe(int(width * 0.8), row, int(width * 0.1), row)
    d.tap("Ordner")
    d.find("Familienabend")
    time.sleep(2)
    d.shot("06 Ordner")


def mark():
    """„Als gesehen markieren“ wirkt im Raster, ohne dass man die Seite neu lädt."""
    def hold(title):
        node = d.find(title, last=True)
        shell(f"input swipe {node['x']} {node['y']} {node['x']} {node['y']} 1100")
        time.sleep(1.5)

    d.tap("Mediathek")
    row = d.find("Anime")["y"]
    d.swipe(int(width * 0.2), row, int(width * 0.9), row)
    d.tap("Filme")
    d.find("Am besten bewertet", 20)
    up(2)
    d.find("Alle Filme")
    up()
    title = next(text for text in d.texts() if text.endswith(tuple(f" {number}, {year}" for number in range(1, 9) for year in range(1980, 2026))))
    hold(title)
    d.tap("Als gesehen markieren")
    time.sleep(3)
    d.shot("06 Gesehen")
    hold(title)
    d.find("Als ungesehen markieren", 10)
    d.key("BACK")


def live():
    d.tap("Mediathek")
    d.tap("Live-TV")
    d.find("1 · Nordfunk 1")
    d.shot("07 Live-TV")


def details():
    d.tap("Start")
    d.tap("Nordlicht")
    d.find("Weiter ab")
    time.sleep(2)
    d.shot("08 Film")
    up()
    d.shot("09 Film unten")
    d.key("BACK")


def series():
    d.tap("Suche", last=True)
    d.find("Stöbern", 30)
    time.sleep(1)
    d.shot("10 Suche")
    d.type(0, "hafen")
    d.find("Hafenviertel", 20)
    time.sleep(2)
    d.shot("11 Vorschläge")
    d.key("BACK")
    d.tap("Hafenviertel")
    d.find("Staffel 1", 20)
    up()
    d.find("4. Ebbe")
    d.shot("12 Serie")


def play(title, name):
    """Spielt einen Titel und prüft, dass die Zeit wirklich läuft."""
    def run():
        d.tap("Suche", last=True)
        d.type(0, title.split()[0].lower())
        time.sleep(3)
        d.key("BACK")
        d.tap(title)
        d.tap("Abspielen", 20)
        d.watch()
        d.shot(name)
        assert d.has_sound(), "Kein Ton."
    return run


def versions():
    """Zwei Fassungen desselben Films mit DTS und TrueHD, ausgewählt über „Quelle wählen“."""
    d.tap("Start")
    d.tap("Nordlicht")
    problems = []
    for wanted, name in (("Für unterwegs", "DTS"), ("4K Fassung", "TrueHD")):
        d.tap("Von vorn", 20)
        d.find("Quelle wählen", 20)
        if name == "DTS":
            d.shot("17 Quelle wählen")
        d.tap(wanted)
        try:
            d.watch()
            assert d.has_sound(), "Kein Ton."
        except AssertionError as error:
            problems.append(f"{name}: {error}")
        # Ein Druck in die Mitte zeigt die Bedienung und damit, welches Format läuft.
        shell(f"input tap {max(width, height) // 3} {min(width, height) // 3}")
        time.sleep(1)
        d.shot(f"17 {name}")
        d.key("BACK")
        time.sleep(3)
    d.key("BACK")
    assert not problems, "; ".join(problems)


def controls():
    """Spulen über die Zeitleiste, Untertitel einschalten, Ende melden."""
    # Angehalten bleibt die Bedienung stehen und lässt sich auslesen.
    d.key("MEDIA_PAUSE")
    left, top, right, bottom = d.find("Zeitleiste")["bounds"]
    d.shot("14 Bedienung")
    shell(f"input tap {left + (right - left) * 6 // 10} {(top + bottom) // 2}")
    time.sleep(3)
    now = d.player()[1]
    assert 48 < now < 60, f"Nach dem Tippen auf die Zeitleiste steht der Film bei {now}."
    d.tap("Untertitel")
    d.shot("15 Untertitel wählen")
    d.tap("Deutsch")
    d.key("MEDIA_PLAY")
    time.sleep(6)
    d.shot("16 Untertitel")
    before = d.player()[1]
    d.key("MEDIA_FAST_FORWARD")
    time.sleep(2)
    after = d.player()[1]
    assert after > before + 9, f"Kein Sprung nach vorn: {before} → {after}"
    d.key("BACK")
    d.find("Salzwind", 20)
    assert any(entry["Pfad"].endswith("Stopped") for entry in reports()), "Der Server hat kein Ende gemeldet bekommen."


def settings():
    d.tap("Start")
    d.tap("Einstellungen")
    d.find("Aussehen")
    d.shot("18 Einstellungen")
    d.tap("Deine Figur")
    d.find("Überrasch mich!")
    time.sleep(1)
    d.shot("19 Figur")
    d.tap("Überrasch mich!")
    time.sleep(0.6)
    d.shot("20 Figur überrascht")
    up()
    d.shot("21 Figur Auswahl")
    d.key("BACK")


def styles():
    d.tap("Aussehen")
    d.find("Abspielen")
    d.shot("22 Aussehen")
    d.tap("Anime")
    time.sleep(1.5)
    d.shot("23 Stil Anime")
    d.key("BACK")
    d.tap("Start")
    time.sleep(2)
    d.shot("24 Start im Stil Anime")


def trackers():
    d.tap("Einstellungen")
    up()
    d.tap("Tracker")
    d.find("Trakt")
    d.shot("25 Tracker")
    d.key("BACK")


def discover():
    """„Erkunden“ mit den nachgespielten Trackern: Dienste wechseln, anmelden, Merkliste, Bewertung, Suche, Weg zum eigenen Server."""
    def lists():
        return json.load(urllib.request.urlopen("http://127.0.0.1:8097/merkliste"))

    d.tap("Erkunden")
    d.find("Angesagte Filme", 30)
    time.sleep(2)
    d.shot("30 Erkunden")
    # Aus den Einstellungen geht es dorthin zurück, wo man war.
    d.tap("Einstellungen")
    d.find("Aussehen", 10)
    d.key("BACK")
    d.find("Angesagte Filme", 10)
    for service, wanted in (("Simkl", "Simkl Trending: Filme"), ("WeTrakr", "Angesagte Filme"), ("AniList", "Gerade angesagt")):
        d.tap(service)
        d.find(wanted, 20)
        time.sleep(1.5)
        d.shot(f"31 Erkunden {service}")
    d.tap("Trakt")
    d.tap("Bei Trakt anmelden")
    d.tap("Bei Trakt anmelden")
    time.sleep(6)
    # Die Anmeldeseite hat sich im Browser geöffnet. Zurück in die App, dort ist die Bestätigung schon da.
    d.start()
    d.find("Angemeldet", 30)
    d.key("BACK")
    d.find("Merkliste", 30)
    d.find("Heute", 20)
    time.sleep(1)
    d.shot("32 Erkunden angemeldet")
    d.tap("Orbit Neun")
    d.find("Von der Merkliste nehmen", 20)
    time.sleep(1.5)
    d.shot("33 Titel")
    d.tap("Von der Merkliste nehmen")
    d.find("Von der Merkliste genommen.", 20)
    assert "('show', 2)" not in lists()["Listen"]["trakt"], "Der Titel steht noch auf der Merkliste."
    d.tap("Auf die Merkliste")
    d.find("Steht jetzt auf deiner Merkliste.", 20)
    d.tap("Bewerten")
    d.tap("Mit 8 bewerten")
    d.find("Mit 8 von 10 bewertet.", 20)
    assert lists()["Bewertungen"][-1]["trakt"]["shows"][0]["rating"] == 8, "Die Bewertung fehlt."
    d.key("BACK")
    d.type(0, "nordlicht")
    d.key("ENTER")
    d.find("„nordlicht“ bei Trakt", 20)
    d.tap("Nordlicht, 2025, auf deinem Server", 20)
    d.tap("Auf deinem Server öffnen", 20)
    d.find("Weiter ab", 20)
    d.key("BACK", "BACK", "BACK")
    d.tap("Alle anzeigen: Angesagte Filme", 20) if any(text.startswith("Alle anzeigen: Angesagte Filme") for text in d.texts()) else None
    time.sleep(2)
    d.shot("34 Alle")


def downloads():
    d.tap("Mediathek")
    d.tap("Salzwind")
    d.tap("Herunterladen", 20)
    d.tap("Downloads")
    d.find("Salzwind")
    end = time.time() + 40
    while time.time() < end and not any("MB" in text and "von" not in text and "belegt" not in text for text in d.texts()):
        time.sleep(1)
    d.shot("26 Downloads")
    d.tap("Salzwind")
    time.sleep(8)
    playing = d.player()
    d.shot("27 Offline")
    assert playing[0], "Die geladene Datei läuft nicht."


d.check("Anmelden", login, is_needed=True)
# Zwei Hälften, die unabhängig voneinander auf zwei Rechnern laufen.
if sys.argv[2] == "Seiten":
    d.check("Startseite", home)
    d.check("Mediathek", library)
    d.check("Gesehen", mark)
    d.check("Live-TV", live)
    d.check("Filmseite", details)
    d.check("Suche und Serie", series)
    d.check("Einstellungen und Figur", settings)
    d.check("Stile", styles)
    d.check("Tracker", trackers)
    d.check("Erkunden", discover)
else:
    d.check("Abspielen", play("Salzwind", "13 Player"))
    d.check("Spulen und Beenden", controls)
    d.check("Quelle wählen, DTS und TrueHD", versions)
    d.check("Downloads", downloads)
d.finish()
