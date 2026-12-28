"""Zählt, wie oft die App Android eine Änderung meldet, während auf der Anmeldeseite nichts passiert. Hilft beim Suchen von Dauerlast."""
import collections
import re
import sys
import time

from geraet import PACKAGE, Device, shell

d = Device(sys.argv[1])


def count(name):
    shell(f"dumpsys gfxinfo {PACKAGE} reset", check=False)
    events = shell("timeout 5 uiautomator events", check=False)
    kinds = collections.Counter(re.findall(r"EventType: (\w+).*?PackageName: ([\w.]+)", events))
    places = collections.Counter(re.findall(r"BoundsInParent: (Rect\([^)]*\)).*?BoundsInScreen", events) or re.findall(r"ClassName: ([\w.]+)", events))
    frames = re.search(r"Total frames rendered: (\d+)", shell(f"dumpsys gfxinfo {PACKAGE}", check=False))
    load = shell(f"top -b -n 1 -p $(pidof {PACKAGE}) | tail -1", check=False).split()
    print(f"  {name}: {kinds.most_common(3)}, {places.most_common(4)}, Bilder {frames and frames[1]}, Last {load[8:9]}", flush=True)


d.start()
time.sleep(6)
count("Anmeldung")
d.shot("a Anmeldung")
d.key("TAB")
time.sleep(1)
count("nach TAB")
d.shot("b nach TAB")
shell("settings put global animator_duration_scale 0")
d.stop()
d.start()
time.sleep(5)
count("ohne Animationen")
d.shot("c ohne Animationen")
d.key("TAB")
count("ohne Animationen nach TAB")
d.shot("d ohne Animationen nach TAB")
