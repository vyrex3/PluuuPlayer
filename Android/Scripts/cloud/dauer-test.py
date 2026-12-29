"""Benutzt die App zehn Minuten lang ohne Pause und misst dabei Speicher, Fäden und ruckelnde Bilder. Am Ende tippt Android selbst wild herum.

Teil „Handy“: feste Runden mit Blättern, Film, Folgen, Sendern, Drehen und Weggehen. Teil „Fernseher“: gewürfelte Tasten der Fernbedienung, immer dieselbe Folge.
"""
import json
import random
import re
import sys
import time
import urllib.request

from geraet import PACKAGE, Device, adb, shell

d = Device(sys.argv[1])
isTv = sys.argv[2] == "Fernseher"
for port in (8097, 5055, 7878):
    adb("reverse", f"tcp:{port}", f"tcp:{port}")
if not isTv:
    shell(f"pm grant {PACKAGE} android.permission.POST_NOTIFICATIONS", check=False)
width, height = d.size()
MINUTES = 8
values = []


def server(path):
    return json.load(urllib.request.urlopen(f"http://127.0.0.1:8097/{path}"))


def wait(what, check, seconds=25):
    end = time.time() + seconds
    while not (found := check()):
        assert time.time() < end, f"Nach {seconds} Sekunden immer noch nicht: {what}"
        time.sleep(0.5)
    return found


def last_item():
    entries = server("berichte")
    return entries[-1].get("ItemId") if entries and not entries[-1]["Pfad"].endswith("Stopped") else None


def measure(name):
    """Speicher und Fäden auf der Startseite, dazu, wie viele Bilder seit dem letzten Mal zu spät kamen."""
    time.sleep(4)
    process = shell(f"pidof {PACKAGE}", check=False).strip()
    text = shell(f"dumpsys meminfo {PACKAGE}", check=False)
    total = int(re.search(r"TOTAL(?: PSS)?:?\s+(\d+)", text)[1]) // 1024
    screens = re.search(r"Activities:\s+(\d+)", text)
    threads = int(shell(f"ps -T -p {process} | wc -l", check=False).strip() or 0)
    frames = shell(f"dumpsys gfxinfo {PACKAGE}", check=False)
    late = re.search(r"Janky frames: \d+ \(([\d.]+)%\)", frames)
    shell(f"dumpsys gfxinfo {PACKAGE} reset", check=False)
    values.append((total, threads))
    print(f"    {name}: {total} MB, {threads} Fäden, {screens and screens[1]} Fenster, zu späte Bilder {late and late[1]} %", flush=True)


def rest():
    """Nach einer Minute Ruhe darf nur noch da sein, was die App wirklich braucht. Was dann noch liegt, ist ein Leck."""
    home()
    time.sleep(70)
    process = shell(f"pidof {PACKAGE}", check=False).strip()
    shell(f"am send-trim-memory {process} RUNNING_CRITICAL", check=False)
    time.sleep(6)
    measure("Nach einer Minute Ruhe")
    names = shell(f"ps -T -p {process} -o CMD | sort | uniq -c | sort -rn | head -14", check=False)
    print("    Fäden: " + ", ".join(" ".join(line.split()) for line in names.splitlines()), flush=True)
    (total, threads), _ = values[-1], values.pop()
    assert total < values[0][0] * 1.5 + 30, f"Nach der Ruhe bleiben {total} MB belegt, am Anfang waren es {values[0][0]} MB."
    assert threads < values[0][1] + 15, f"Nach der Ruhe laufen {threads} Fäden, am Anfang waren es {values[0][1]}."


def login():
    d.start()
    d.find("Verbinden", 60)
    if isTv:
        d.key("DPAD_DOWN")
        for _ in range(4):
            if any(node["field"] and node["focused"] for node in d.nodes()):
                break
            d.key("DPAD_DOWN")
        d.write("127.0.0.1:8097")
        d.key("ENTER")
    else:
        d.type(0, "127.0.0.1:8097")
        d.key("ENTER")
    d.find("482913", 40)
    # Der Beispielserver bestätigt den Code nach einer halben Minute selbst.
    d.find("Weiter geht's!", 70)


def home():
    """Zurück zur Startseite, egal wo die App gerade steht."""
    for _ in range(6):
        if "Weiter geht's!" in d.texts():
            return
        d.key("BACK")
        if not shell("dumpsys activity activities | grep -E 'mResumedActivity|topResumedActivity'", check=False).count(PACKAGE):
            d.start()
            time.sleep(2)
    d.stop()
    d.start()
    d.find("Weiter geht's!", 40)


def up(times=1):
    for _ in range(times):
        shell(f"input swipe {width // 2} {height * 3 // 4} {width // 2} {height // 4} 200")
        time.sleep(0.4)


def browse():
    for page in ("Mediathek", "Erkunden", "Suche", "Start"):
        d.tap(page, last=page == "Suche")
        up(3)
        time.sleep(0.5)


def film():
    d.tap("Start")
    d.tap("Nordlicht")
    d.tap("Von vorn", 20)
    d.tap("4K Fassung", 20)
    wait("Der Film läuft", lambda: d.player()[0] and d.player()[1] > 1, 40)
    # Weggehen und wiederkommen, vorspulen, beenden
    d.key("MEDIA_FAST_FORWARD", "MEDIA_FAST_FORWARD", "MEDIA_REWIND")
    d.key("HOME")
    time.sleep(2)
    d.start()
    time.sleep(2)
    d.key("BACK")
    time.sleep(1)
    home()


def episodes():
    d.tap("Suche", last=True)
    d.type(0, "hafen")
    time.sleep(2)
    d.key("BACK")
    d.tap("Hafenviertel", 20)
    d.find("Staffel 1", 20)
    up()
    d.tap("1. Flut abspielen", 20)
    wait("Die Folge läuft", lambda: d.player()[0] and d.player()[1] > 1, 40)
    d.key("MEDIA_NEXT")
    wait("Die nächste Folge läuft", lambda: last_item() == "x2", 30)
    d.key("BACK")
    time.sleep(1)
    home()


def channels():
    d.tap("Mediathek")
    d.tap("Live-TV")
    d.tap("Nordfunk 1 einschalten", 20)
    wait("Der Sender läuft", lambda: last_item() == "c0")
    # Schnell durchschalten, ohne auf ein Bild zu warten.
    shell("input keyevent KEYCODE_CHANNEL_UP; input keyevent KEYCODE_CHANNEL_UP; input keyevent KEYCODE_CHANNEL_DOWN; input keyevent KEYCODE_CHANNEL_DOWN")
    time.sleep(4)
    d.key("BACK")
    wait("Alle Anschlüsse sind wieder frei", lambda: not server("sender-offen"), 15)
    home()


def turn():
    """Drehen, während eine Liste offen ist."""
    d.tap("Mediathek")
    shell("settings put system accelerometer_rotation 0")
    for side in (1, 0, 1, 0):
        shell(f"settings put system user_rotation {side}")
        time.sleep(1.2)
    d.tap("Start")


def rounds():
    end, number = time.time() + MINUTES * 60, 0
    while time.time() < end:
        number += 1
        for name, part in (("Blättern", browse), ("Film", film), ("Folgen", episodes), ("Sender", channels), ("Drehen", turn)):
            before = len(d.failed)
            d.check(f"Runde {number}, {name}", part)
            if len(d.failed) > before:
                home()
        home()
        measure(f"Runde {number}")


def walk():
    """Gewürfelte Tasten. Bei einem Absturz stehen die letzten im Protokoll."""
    dice = random.Random(11)
    keys = ["DPAD_DOWN"] * 7 + ["DPAD_RIGHT"] * 7 + ["DPAD_UP"] * 4 + ["DPAD_LEFT"] * 4 + ["DPAD_CENTER"] * 6 + ["BACK"] * 3 + ["MEDIA_PLAY_PAUSE", "MEDIA_FAST_FORWARD", "MEDIA_REWIND", "MEDIA_NEXT", "CHANNEL_UP", "CHANNEL_DOWN"]
    end, number, process = time.time() + MINUTES * 60, 0, shell(f"pidof {PACKAGE}").strip()
    while time.time() < end:
        number += 1
        until, pressed = time.time() + 50, []
        while time.time() < until:
            some = [dice.choice(keys) for _ in range(8)]
            pressed += some
            shell("; ".join(f"input keyevent KEYCODE_{key}" for key in some))
            now = shell(f"pidof {PACKAGE}", check=False).strip()
            if now and now != process or not now and "FATAL" in shell("logcat -d -t 200", check=False):
                d.shot(f"Absturz {number}")
                process = now
                raise AssertionError(f"Die App ist abgestürzt. Letzte Tasten: {pressed[-24:]}")
        d.shot(f"Runde {number}")
        if "Verbinden" in (texts := d.texts()) and "Quick Connect" not in texts and any("Adresse" in text for text in texts):
            print("    Die Tasten haben das Konto abgemeldet, neu anmelden", flush=True)
            login()
        home()
        wait("Alle Anschlüsse sind wieder frei", lambda: not server("sender-offen"), 15)
        measure(f"Runde {number} nach {len(pressed)} Tasten")


def monkey():
    """Android tippt und wischt selbst, schneller als jeder Mensch."""
    kinds = "--pct-syskeys 0 --pct-appswitch 0 --pct-anyevent 0 " + ("--pct-touch 0 --pct-motion 0 --pct-nav 60 --pct-majornav 40" if isTv else "--pct-touch 60 --pct-motion 30 --pct-nav 5 --pct-majornav 5")
    text = shell(f"monkey -p {PACKAGE} -s 7 --throttle 60 {kinds} 1200 2>&1 | tail -30", check=False, timeout=240)
    print("    " + "\n    ".join(text.strip().splitlines()[-4:]), flush=True)
    assert "CRASH" not in text and "NOT RESPONDING" not in text, text[-1500:]


def steady():
    assert len(values) >= 3, f"Nur {len(values)} Messungen."
    (first, before), (last, after) = values[1], values[-1]
    assert last < first * 1.35 + 40, f"Der Speicher wächst: {[value[0] for value in values]} MB"
    assert after < before + 25, f"Fäden bleiben liegen: {[value[1] for value in values]}"


d.check("Anmelden", login, is_needed=True)
measure("Am Anfang")
if isTv:
    d.check("Neun Minuten Fernbedienung", walk)
else:
    rounds()
d.check("Speicher und Fäden bleiben gleich", steady)
d.check("Nach einer Minute Ruhe ist alles frei", rest)
d.check("Android tippt wild herum", monkey)
d.finish()
