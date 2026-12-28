"""Geht die App im Fernseher-Emulator nur mit den Tasten der Fernbedienung durch. Erwartet den Beispielserver auf Port 8097."""
import sys
import time

from geraet import Device, adb

d = Device(sys.argv[1])
adb("reverse", "tcp:8097", "tcp:8097")
MENU = ["Start", "Filme", "Serien", "Anime", "Live-TV", "Ordner", "Downloads", "Suche", "Einstellungen"]


def focused():
    node = next((node for node in d.nodes() if node["focused"]), None)
    return "" if node is None else node["text"] or "Eingabefeld"


def walk(key, wanted, most=14):
    """Drückt eine Richtungstaste, bis das Gesuchte ausgewählt ist."""
    seen = []
    for _ in range(most + 1):
        now = focused()
        if now.startswith(wanted):
            return
        seen.append(now)
        d.key(key)
    raise AssertionError(f"„{wanted}“ mit {key} nicht erreicht, ausgewählt waren: {seen}")


def area(name):
    """Geht in die Leiste links und öffnet einen Bereich."""
    for _ in range(12):
        if focused() in MENU:
            break
        d.key("DPAD_LEFT")
    now = focused()
    assert now in MENU, f"Die Leiste ist nicht erreichbar, ausgewählt ist „{now}“."
    steps = MENU.index(name) - MENU.index(now)
    d.key(*["DPAD_DOWN" if steps > 0 else "DPAD_UP"] * abs(steps))
    assert focused() == name, f"Erwartet „{name}“, ausgewählt ist „{focused()}“."
    d.key("DPAD_CENTER")
    time.sleep(2)


def login():
    d.start()
    d.find("Verbinden", 60)
    d.shot("01 Anmeldung")
    walk("DPAD_DOWN", "Eingabefeld", 4)
    d.shot("02 Feld ausgewählt")
    d.write("127.0.0.1:8097")
    walk("DPAD_DOWN", "Verbinden", 4)
    d.key("DPAD_CENTER")
    d.find("482913", 30)
    d.shot("03 Quick Connect")
    # Der Beispielserver bestätigt den Code nach einer halben Minute selbst.
    d.find("Weiterschauen", 60)


def home():
    time.sleep(3)
    d.shot("04 Start")
    d.key("DPAD_RIGHT", "DPAD_DOWN", "DPAD_RIGHT")
    d.shot("05 Start mit Auswahl")
    area("Filme")
    d.find("Alle Filme", 20)
    d.shot("06 Leiste offen")


def film():
    d.key("DPAD_RIGHT")
    walk("DPAD_DOWN", "Nordlicht", 8)
    d.shot("07 Filme")
    d.key("DPAD_CENTER")
    d.find("Weiter ab", 20)
    time.sleep(2)
    d.shot("08 Film")
    now = focused()
    assert now.startswith("Weiter ab"), f"Der Knopf zum Abspielen ist nicht ausgewählt, sondern „{now}“."
    d.key("BACK")
    time.sleep(1.5)
    assert focused().startswith("Nordlicht"), f"Nach „Zurück“ steht die Auswahl auf „{focused()}“."


def play():
    area("Suche")
    d.key("DPAD_RIGHT")
    walk("DPAD_UP", "Eingabefeld", 6)
    d.write("salz")
    time.sleep(3)
    walk("DPAD_DOWN", "Salzwind", 4)
    d.shot("09 Suche")
    d.key("DPAD_CENTER")
    d.find("Abspielen", 20)
    time.sleep(1.5)
    d.key("DPAD_CENTER")
    end = time.time() + 40
    while time.time() < end and not d.player()[0]:
        time.sleep(1)
    first = d.player()
    d.shot("10 Player")
    time.sleep(6)
    second = d.player()
    d.shot("11 Bild ohne Bedienung")
    assert first[0] and second[1] > first[1] + 3, f"Die Wiedergabe läuft nicht: {first}, {second}"
    assert d.has_sound(), "Kein Ton."


def remote():
    before = d.player()[1]
    d.key("DPAD_RIGHT", "DPAD_CENTER")
    time.sleep(2)
    after = d.player()[1]
    d.shot("12 Gesprungen")
    assert after > before + 7, f"Kein Sprung nach vorn: {before} → {after}"
    d.key("MEDIA_PLAY_PAUSE")
    time.sleep(1)
    first = d.player()
    time.sleep(2)
    assert not d.player()[0] or not first[0], "Pause wirkt nicht."
    d.key("MEDIA_PLAY_PAUSE")
    d.key("BACK")
    time.sleep(1)
    d.key("BACK")
    time.sleep(2)
    assert not d.player()[0], "Der Player ist nach „Zurück“ noch offen."


def live():
    area("Live-TV")
    d.find("1 · Nordfunk 1", 20)
    d.key("DPAD_RIGHT")
    d.shot("13 Live-TV")


def settings():
    area("Einstellungen")
    d.key("DPAD_RIGHT")
    walk("DPAD_UP", "Aussehen", 4)
    walk("DPAD_DOWN", "Deine Figur", 3)
    d.shot("14 Einstellungen")
    d.key("DPAD_CENTER")
    d.find("Überrasch mich!", 10)
    walk("DPAD_DOWN", "Überrasch mich!", 4)
    d.key("DPAD_CENTER")
    time.sleep(1)
    d.shot("15 Figur")
    d.key("BACK")


d.check("Anmelden mit Quick Connect", login, is_needed=True)
d.check("Startseite und Leiste", home)
d.check("Filme und Filmseite", film)
d.check("Suchen und abspielen", play)
d.check("Fernbedienung im Player", remote)
d.check("Live-TV", live)
d.check("Einstellungen und Figur", settings)
d.finish()
