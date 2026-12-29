"""Misst, wie schnell die App startet: ganz neu, und nachdem Android sie mit ihrer Startliste (baselineProfiles) übersetzt hat. So läuft sie nach der ersten Nacht am Strom."""
import re
import statistics
import sys
import time

from geraet import PACKAGE, Device, shell

d = Device(sys.argv[1])


def starts(name):
    values = []
    for _ in range(9):
        shell(f"am force-stop {PACKAGE}")
        time.sleep(1.5)
        text = shell(f"am start -W -n {PACKAGE}/.MainActivity")
        values.append(int(re.search(r"TotalTime: (\d+)", text)[1]))
        time.sleep(2.5)
    steps = [re.search(r"PluuuStart\S*\s*: (.*)", line)[1] for line in shell("logcat -d -s PluuuStart", check=False).splitlines() if "PluuuStart" in line and "ms" in line]
    print(f"  {name}, Schritte zuletzt: {', '.join(steps[-4:])}", flush=True)
    # Der erste Start holt die Dateien noch von der Festplatte.
    print(f"  {name}: im Mittel {statistics.median(values[1:]):.0f} ms, einzeln {values}", flush=True)
    return statistics.median(values[1:])


def scroll(name):
    """Blättert auf der Anmeldeseite nicht, sondern misst nach dem Start, wie viele Bilder zu spät kamen."""
    shell(f"am force-stop {PACKAGE}")
    shell(f"am start -W -n {PACKAGE}/.MainActivity")
    time.sleep(6)
    text = shell(f"dumpsys gfxinfo {PACKAGE}", check=False)
    print(f"  {name}: {re.search(r'Janky frames: .*', text)[0]}, {re.search(r'90th percentile: .*', text)[0]}", flush=True)


def compare():
    shell(f"cmd package compile --reset {PACKAGE}", check=False)
    before = starts("Frisch installiert")
    scroll("Frisch installiert")
    time.sleep(3)
    print("  " + shell(f"cmd package compile -m speed-profile -f {PACKAGE}", check=False).strip(), flush=True)
    after = starts("Mit Startliste übersetzt")
    scroll("Mit Startliste übersetzt")
    print("  " + "\n  ".join(line.strip() for line in shell(f"dumpsys package dexopt | grep -A6 '\\[{PACKAGE}\\]'", check=False).splitlines()), flush=True)
    print(f"  Unterschied: {(1 - after / before) * 100:.0f} %", flush=True)


d.check("Start messen", compare)
d.finish()
