"""Geht die App im Handy-Emulator einmal durch. Erwartet den Beispielserver auf Port 8097 mit Testfilmen."""
import json
import os
import re
import sys
import time
import urllib.request

from geraet import PACKAGE, Device, adb, shell

d = Device(sys.argv[1])
adb("reverse", "tcp:8097", "tcp:8097")
shell(f"pm grant {PACKAGE} android.permission.POST_NOTIFICATIONS", check=False)
width, height = d.size()


def server(path):
    return json.load(urllib.request.urlopen(f"http://127.0.0.1:8097/{path}"))


def reports():
    return server("berichte")


def wait(what, check, seconds=30):
    """Wartet, bis etwas eintritt, und gibt das Ergebnis zurück."""
    end = time.time() + seconds
    while not (found := check()):
        assert time.time() < end, f"Nach {seconds} Sekunden immer noch nicht: {what}"
        time.sleep(0.7)
    return found


def playing(item, method=None):
    """Meldungen an den Server, dass ein Titel läuft."""
    return [entry for entry in reports() if entry.get("ItemId") == item and entry["Pfad"] == "Sessions/Playing" and method in (None, entry["PlayMethod"])]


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


def guide():
    """Programmübersicht: jetzt und danach, Zeitachse, Suche und Lieblingssender."""
    d.tap("Mediathek")
    d.tap("Live-TV")
    d.find("Nordfunk 1 einschalten", 20)
    wait("Programm zu den Sendern", lambda: any(re.match(r"\d\d:\d\d  \S", text) for text in d.texts()), 20)
    d.shot("40 Jetzt und danach")
    d.tap("Programm")
    wait("Sendungen mit Uhrzeit", lambda: any(re.match(r"Nordfunk 1, \d\d:\d\d: ", text) for text in d.texts()), 20)
    d.shot("41 Programmübersicht")
    d.tap("20:15")
    time.sleep(2)
    d.shot("42 Abend")
    d.tap("Später")
    # Weit vorausschauen: Für jeden Tag, den der Server kennt, gibt es einen Knopf.
    d.tap("Morgen")
    wait("Sendungen von morgen", lambda: any(re.match(r"Nordfunk 1, \d\d:\d\d: ", text) for text in d.texts()), 20)
    d.shot("42 Morgen")
    d.tap("Jetzt läuft")
    d.type(0, "550")
    d.find("Programm von Sender 550", 20)
    d.shot("43 Suche")
    d.key("BACK")
    d.tap("Leeren")
    d.tap("Lieblingssender")
    d.find("Programm von Doku Plus", 15)
    assert "Programm von Kanal Blau" not in d.texts(), "Der Filter zeigt auch andere Sender."
    d.tap("Lieblingssender")
    d.tap("Jetzt")


def channel():
    """Sender einschalten, wegschalten, bevor ein Bild da ist, und die Notwege."""
    d.tap("Nordfunk 1 einschalten", 20)
    wait("Der Sender läuft", lambda: playing("c0"))
    d.moves()
    shell(f"input tap {max(width, height) // 3} {min(width, height) // 3}")
    time.sleep(1)
    d.shot("44 Sender")
    d.key("BACK")
    wait("Der Anschluss ist wieder frei", lambda: not server("sender-offen"), 10)
    # Der fünfte Sender steht auf dem Handy erst nach etwas Scrollen da. Vorher muss sich das Bild fertig gedreht haben.
    d.find("Kanal Blau einschalten", 20)
    time.sleep(2)
    d.swipe(width // 2, height * 3 // 4, width // 2, height // 2)
    d.tap("Kinderwelle einschalten", 20)
    wait("Der stumme Sender ist offen", lambda: "c4" in server("sender-offen"), 10)
    d.key("BACK")
    wait("Auch der stumme Sender ist wieder frei", lambda: not server("sender-offen"), 10)
    # Der Player dreht das Handy. Früher stand die Liste danach wieder ganz oben.
    d.find("Kinderwelle einschalten", 15)
    time.sleep(4)
    assert "Kinderwelle einschalten" in d.texts(), "Nach dem Player steht die Liste nicht mehr an derselben Stelle."
    d.tap("Kinderwelle einschalten", 20)
    wait("Der Server wandelt den stummen Sender um", lambda: playing("c4", "Transcode"), 60)
    assert server("anfragen")[-1]["Umwandeln"] == "ts", "Bestellt war das falsche Format."
    assert len(server("sender-offen")) == 1, "Es ist mehr als ein Anschluss belegt."
    d.key("BACK")
    wait("Der Anschluss ist wieder frei", lambda: not server("sender-offen"), 10)
    d.tap("Sport Direkt einschalten", 20)
    d.find("Der Server konnte den Sender nicht öffnen", 20)
    d.shot("45 Kein Sender")
    d.key("BACK")


def quality():
    d.tap("Suche", last=True)
    d.type(0, "uhrwerk")
    time.sleep(3)
    d.key("BACK")
    d.tap("Das Uhrwerk")
    d.tap("Qualität beim Schauen", 20)
    d.shot("46 Qualität")
    d.tap("720p")
    d.tap("Abspielen")
    wait("Der Server wandelt den Film um", lambda: playing("m7", "Transcode"))
    wanted = [entry for entry in server("anfragen") if entry["Id"] == "m7"][-1]
    assert wanted["Bitrate"] == 5_000_000 and not wanted["Direkt"], f"Bestellt war {wanted}."
    d.watch()
    d.key("BACK")
    d.tap("Qualität beim Schauen", 20)
    d.tap("Original")
    d.key("BACK")


def resume():
    """Weiterschauen, wo Trakt aufgehört hat, und danach das Lied dazu."""
    d.tap("Start")
    d.tap("Einstellungen")
    d.find("Aussehen")
    for _ in range(4):
        if "Tracker" in d.texts():
            break
        up()
    d.tap("Tracker")
    d.tap("Trakt")
    d.tap("Bei Trakt anmelden")
    time.sleep(6)
    d.start()
    d.find("Angemeldet", 30)
    d.tap("Weiterschauen, wo Trakt aufgehört hat")
    d.shot("47 Tracker")
    d.key("BACK", "BACK", "BACK")
    d.tap("Start")
    d.find("Weiterschauen mit Trakt", 30)
    time.sleep(2)
    d.shot("48 Weiterschauen")
    d.tap("Neonregen")
    d.find("Weiter ab 0:25", 20)
    d.shot("49 Weiter ab")
    d.tap("Weiter ab 0:25")
    first = wait("Der Film läuft", lambda: playing("m4"))[0]
    assert first["PositionTicks"] >= 240_000_000, f"Der Film begann bei {first['PositionTicks'] / 1e7} Sekunden."
    d.watch()


def song():
    d.key("MEDIA_PAUSE")
    d.tap("Welches Lied läuft?", 20)
    d.find("Salz auf der Haut", 30)
    d.find("Die Leuchttürme", 5)
    d.shot("50 Lied")
    d.tap("Lied schließen")
    d.key("BACK")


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


def characters():
    """Im Anime stehen neben den Folgen die Figuren mit Bild, Namen und Kräften."""
    d.tap("Suche", last=True)
    d.type(0, "klingen")
    time.sleep(3)
    d.key("BACK")
    d.tap("Klingen im Nebel")
    d.find("Folgen", 20)
    d.tap("Charaktere")
    d.find("Charaktere ·", 20)
    wait("Deutsche Texte", lambda: any("Hauptfigur · Kräfte" in text for text in d.texts()), 15)
    time.sleep(2)
    d.shot("35 Charaktere")
    up()
    d.shot("36 Charaktere unten")
    d.swipe(width // 2, height // 4, width // 2, height * 3 // 4)
    first = next(node for node in d.nodes() if node["text"] == "Hauptfigur · Kräfte")
    shell(f"input tap {first['x']} {first['y']}")
    d.find("Über die Figur", 15)
    time.sleep(1)
    d.shot("37 Figur groß")
    d.key("BACK", "BACK")
    # Ein echter Anime mit den Bildern und Texten von AniList. Nur fürs Auge, die fremden Dienste dürfen gerade ausfallen.
    try:
        d.type(0, "frieren")
        time.sleep(3)
        d.key("BACK")
        d.tap("Frieren: Nach dem Ende der Reise")
        d.tap("Charaktere", 20)
        time.sleep(10)
        up()
        d.shot("37 Echter Anime")
        d.tap("Frieren", 5)
        time.sleep(3)
        d.shot("37 Echte Figur")
        d.key("BACK", "BACK")
    except AssertionError as error:
        print("    Hinweis:", str(error)[:200], flush=True)


def dark():
    """Dark und Ultra Dark: Der Grund ist im zweiten wirklich schwarz."""
    d.tap("Start")
    d.tap("Einstellungen")
    d.tap("Aussehen")
    for name, picture in (("Dark", "38 Dark"), ("Ultra Dark", "39 Ultra Dark")):
        d.tap(name)
        time.sleep(1)
        d.key("BACK")
        d.tap("Start") if "Start" in d.texts() else None
        time.sleep(2)
        d.shot(picture)
        d.tap("Einstellungen")
        d.tap("Aussehen")
    # Die Reihe steht beim gewählten Stil. Cartoon ist der erste, also ganz nach links.
    row = d.find("Ultra Dark")["y"]
    d.swipe(int(width * 0.3), row, int(width * 0.9), row)
    d.tap("Cartoon")
    d.key("BACK")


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
    target = float(os.environ.get("PLUUU_DAUER", "90")) * 0.6
    assert abs(now - target) < 6, f"Nach dem Tippen auf die Zeitleiste steht der Film bei {now} statt {target}."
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
    # Vorn stehen Cartoon, Dark und Ultra Dark, die übrigen Stile liegen rechts daneben.
    row = d.find("Dark")["y"]
    d.swipe(int(width * 0.8), row, int(width * 0.3), row)
    d.tap("Anime")
    time.sleep(1.5)
    d.shot("23 Stil Anime")
    d.key("BACK")
    d.tap("Start")
    time.sleep(2)
    d.shot("24 Start im Stil Anime")


def trackers():
    d.tap("Einstellungen")
    d.find("Aussehen")
    for _ in range(4):
        if "Tracker" in d.texts():
            break
        up()
    d.tap("Tracker")
    d.find("Trakt")
    d.shot("25 Tracker")
    d.tap("Omniphile")
    d.find("1. Bei Trakt anmelden")
    d.shot("25 Omniphile")
    d.key("BACK", "BACK")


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
    # Die nächste Folge kommt fünf Stunden später, am Abend also erst morgen.
    wait("Kalender mit der nächsten Folge", lambda: any(re.search(r"(Heute|Morgen), \d\d:\d\d", text) for text in d.texts()), 20)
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
# Drei Teile, die unabhängig voneinander auf drei Rechnern laufen.
if sys.argv[2] == "Seiten":
    d.check("Startseite", home)
    d.check("Mediathek", library)
    d.check("Gesehen", mark)
    d.check("Live-TV", live)
    d.check("Filmseite", details)
    d.check("Suche und Serie", series)
    d.check("Charaktere", characters)
    d.check("Einstellungen und Figur", settings)
    d.check("Stile", styles)
    d.check("Dunkle Stile", dark)
    d.check("Tracker", trackers)
    d.check("Erkunden", discover)
elif sys.argv[2] == "Neues":
    d.check("Programmübersicht", guide)
    d.check("Sender und Notwege", channel)
    d.check("Qualität", quality)
    d.check("Weiterschauen", resume)
    d.check("Lied", song)
else:
    d.check("Abspielen", play("Salzwind", "13 Player"))
    d.check("Spulen und Beenden", controls)
    if os.environ.get("PLUUU_DAUER"):
        # Für den Download gilt wieder die normale Dateigröße.
        videos = os.path.join(os.environ["RUNNER_TEMP"], "videos")
        os.replace(os.path.join(videos, "film-kurz.mkv"), os.path.join(videos, "film.mkv"))
    d.check("Quelle wählen, DTS und TrueHD", versions)
    d.check("Downloads", downloads)
d.finish()
