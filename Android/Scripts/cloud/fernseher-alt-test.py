"""Prüft die App auf Android 9, dem Stand vieler Fire TV Sticks. Drückt nur Tasten, ohne den Bildschirm auszulesen."""
import json
import sys
import time
import urllib.request

from geraet import Device, adb, shell

d = Device(sys.argv[1])
adb("reverse", "tcp:8097", "tcp:8097")


def reports():
    return json.load(urllib.request.urlopen("http://127.0.0.1:8097/berichte"))


def wait_for_film(seconds=45):
    end = time.time() + seconds
    while time.time() < end and not d.player()[0]:
        time.sleep(1)
    first = d.player()
    time.sleep(6)
    second = d.player()
    assert first[0] and second[1] > first[1] + 3, f"Die Wiedergabe läuft nicht: {first}, {second}"


def login():
    d.start()
    time.sleep(8)
    # Das Eingabefeld ist gleich ausgewählt.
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
    d.key("DPAD_DOWN", "DPAD_RIGHT", "DPAD_CENTER")
    time.sleep(4)
    d.shot("04 Filmseite")
    # „Von vorn“, denn der Testfilm ist kürzer als die gemerkte Stelle.
    d.key("DPAD_RIGHT", "DPAD_CENTER")
    time.sleep(4)
    d.shot("05 Quelle wählen")
    d.key("DPAD_CENTER")
    wait_for_film()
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


d.check("Anmelden", login, is_needed=True)
d.check("Abspielen", play)
d.finish()
