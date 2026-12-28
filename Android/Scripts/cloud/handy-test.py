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
    d.write("test")
    d.shot("02 Passwort")
    d.key("ENTER")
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


def live():
    d.tap("Live-TV")
    d.find("1 · Nordfunk 1")
    d.shot("07 Live-TV")


def details():
    d.tap("Mediathek")
    d.tap("Filme")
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
        end = time.time() + 40
        while time.time() < end and not d.player()[0]:
            time.sleep(1)
        first = d.player()
        time.sleep(5)
        second = d.player()
        d.shot(name)
        assert first[0] and second[1] > first[1] + 2, f"Die Wiedergabe läuft nicht: {first}, {second}"
        assert d.has_sound(), "Kein Ton."
    return run


def versions():
    """Zwei Fassungen desselben Films mit DTS und TrueHD, ausgewählt über „Quelle wählen“."""
    d.tap("Mediathek")
    d.tap("Filme")
    d.tap("Nordlicht")
    for wanted, name in (("Für unterwegs", "DTS"), ("4K Fassung", "TrueHD")):
        d.tap("Von vorn", 20)
        d.find("Quelle wählen", 20)
        if name == "DTS":
            d.shot("15 Quelle wählen")
        d.tap(wanted)
        end = time.time() + 30
        while time.time() < end and not d.player()[0]:
            time.sleep(1)
        first = d.player()
        time.sleep(4)
        second, sound = d.player(), d.has_sound()
        d.key("BACK")
        time.sleep(2)
        assert second[1] > first[1] + 2 and sound, f"{name}: {first}, {second}, Ton: {sound}"
    d.key("BACK")


def controls():
    d.swipe(width // 2, height // 2, width // 2, height // 2, 60)
    time.sleep(0.5)
    d.shot("14 Bedienung")
    before = d.player()[1]
    w, h = width, height
    # Doppeltipp rechts springt vor.
    shell(f"input tap {int(max(w, h) * 0.85)} {min(w, h) // 2}; input tap {int(max(w, h) * 0.85)} {min(w, h) // 2}")
    time.sleep(3)
    after = d.player()[1]
    assert after > before + 7, f"Kein Sprung: {before} → {after}"
    d.key("BACK")
    time.sleep(2)
    if d.player()[0]:
        d.key("BACK")
        time.sleep(2)
    assert any(entry["Pfad"].endswith("Stopped") for entry in reports()), "Der Server hat kein Ende gemeldet bekommen."


def settings():
    d.tap("Einstellungen")
    d.find("Aussehen")
    d.shot("16 Einstellungen")
    d.tap("Deine Figur")
    d.find("Überrasch mich!")
    time.sleep(1)
    d.shot("17 Figur")
    d.tap("Überrasch mich!")
    time.sleep(0.6)
    d.shot("18 Figur überrascht")
    up()
    d.shot("19 Figur Auswahl")
    d.key("BACK")


def styles():
    d.tap("Aussehen")
    d.find("Abspielen")
    d.shot("20 Aussehen")
    d.tap("Anime")
    time.sleep(1.5)
    d.shot("21 Stil Anime")
    d.key("BACK")
    d.tap("Start")
    time.sleep(2)
    d.shot("22 Start im Stil Anime")


def trackers():
    d.tap("Einstellungen")
    up()
    d.tap("Tracker")
    d.find("Trakt")
    d.shot("23 Tracker")
    d.key("BACK")


def downloads():
    d.tap("Mediathek")
    d.tap("Filme")
    d.tap("Salzwind")
    d.tap("Herunterladen", 20)
    d.tap("Downloads")
    d.find("Salzwind")
    end = time.time() + 40
    while time.time() < end and not any("MB" in text and "von" not in text and "belegt" not in text for text in d.texts()):
        time.sleep(1)
    d.shot("24 Downloads")
    d.tap("Salzwind")
    time.sleep(8)
    playing = d.player()
    d.shot("25 Offline")
    assert playing[0], "Die geladene Datei läuft nicht."


d.check("Anmelden", login, is_needed=True)
# Zwei Hälften, die unabhängig voneinander auf zwei Rechnern laufen.
if sys.argv[2] == "Seiten":
    d.check("Startseite", home)
    d.check("Mediathek", library)
    d.check("Live-TV", live)
    d.check("Filmseite", details)
    d.check("Suche und Serie", series)
    d.check("Einstellungen und Figur", settings)
    d.check("Stile", styles)
    d.check("Tracker", trackers)
else:
    d.check("Abspielen", play("Salzwind", "13 Player"))
    d.check("Spulen und Beenden", controls)
    d.check("Quelle wählen, DTS und TrueHD", versions)
    d.check("Downloads", downloads)
d.finish()
