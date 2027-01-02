"""Prüft die App auf Android 9 und 7.1, dem Stand vieler Fire TV Sticks (Fire OS 7 und 6). Drückt nur Tasten, ohne den Bildschirm auszulesen."""
import json
import sys
import time
import urllib.request

from geraet import Device, adb, shell

d = Device(sys.argv[1])
adb("reverse", "tcp:8097", "tcp:8097")


def reports():
    return json.load(urllib.request.urlopen("http://127.0.0.1:8097/berichte"))


def login():
    d.start()
    time.sleep(8)
    # Das Eingabefeld ist gleich ausgewählt.
    d.key("DPAD_CENTER")
    time.sleep(2)
    d.key("DPAD_UP", "DPAD_CENTER")
    d.shot("00 Tastatur")
    d.key("BACK")
    time.sleep(1)
    d.key("DEL")
    for part in ("127.", "0.0.", "1:80", "97"):
        shell(f"input text '{part}'")
        time.sleep(0.5)
    d.shot("01 Adresse")
    d.key("ENTER")
    time.sleep(6)
    d.shot("02 Quick Connect")
    # Der Beispielserver bestätigt den Code nach einer halben Minute selbst.
    time.sleep(32)
    d.shot("03 Start")


def play():
    # Der erste Film ist nach dem Start schon ausgewählt.
    d.key("DPAD_CENTER")
    time.sleep(4)
    d.shot("04 Filmseite")
    # „Von vorn“, denn der Testfilm ist kürzer als die gemerkte Stelle.
    d.key("DPAD_RIGHT", "DPAD_CENTER")
    time.sleep(4)
    d.shot("05 Quelle wählen")
    d.key("DPAD_CENTER")
    d.watch()
    d.shot("06 Player")
    assert d.has_sound(), "Kein Ton."
    d.key("DPAD_CENTER")
    time.sleep(1)
    d.shot("07 Angehalten")
    d.key("DPAD_CENTER")
    time.sleep(6)
    d.key("BACK", "BACK")
    time.sleep(3)
    d.shot("08 Zurück")
    assert any(entry["Pfad"].endswith("Stopped") for entry in reports()), "Der Server hat kein Ende gemeldet bekommen."


def live():
    """Öffnet Live-TV und die Programmübersicht. Auf Android 7.1 fehlten der App dort früher die Zeitfunktionen."""
    d.stop()
    d.start()
    time.sleep(10)
    d.key("DPAD_LEFT", "DPAD_DOWN", "DPAD_DOWN", "DPAD_DOWN", "DPAD_DOWN", "DPAD_CENTER")
    time.sleep(6)
    d.shot("09 Live-TV")
    assert d.is_running(), "Die App ist beim Öffnen von Live-TV abgestürzt."
    # Ganz nach rechts bis „Lieblingssender“, von dort eins zurück.
    d.key("DPAD_RIGHT", "DPAD_UP", "DPAD_UP", "DPAD_UP", "DPAD_UP", "DPAD_RIGHT", "DPAD_RIGHT", "DPAD_LEFT")
    d.shot("10 Ansichten")
    d.key("DPAD_CENTER")
    time.sleep(5)
    d.shot("11 Programm")


d.check("Anmelden", login, is_needed=True)
d.check("Abspielen", play)
d.check("Live-TV", live)
d.finish()
