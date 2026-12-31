"""Startet Beispielserver, nachgespielte Dienste und die Erweiterung zusammen, um die App damit auszuprobieren.

python probe.py [weitere Angaben für demo_server.py]. Anmelden: http://127.0.0.1:8097, demo, test.
"""
import pathlib
import subprocess
import sys
import urllib.parse
import urllib.request

import pluuu_entdecken
import simulation

ROOT = pathlib.Path(__file__).resolve().parent.parent
SERVER = "http://127.0.0.1:8097"


class DemoWorld(simulation.World):
    def deliver(self, kind, tmdb, season=None, episode=None):
        name = next(item.get("title") or item["name"] for item in simulation.MOVIES + simulation.SHOWS if item["id"] == tmdb)
        query = urllib.parse.urlencode({"art": kind, "tmdb": tmdb, "titel": name, **({"staffel": season, "folge": episode} if episode else {})})
        urllib.request.urlopen(f"{SERVER}/eintragen?{query}", timeout=10).close()


if __name__ == "__main__":
    demo = subprocess.Popen([sys.executable, str(ROOT / "Windows/Scripts/demo_server.py"), *sys.argv[1:]])
    try:
        world = DemoWorld()
        world.delay = 1.5
        server = pluuu_entdecken.serve(simulation.settings(world, jellyfin=SERVER, PORT="8790", SUCHE_TAKT_SEKUNDEN="1", BIBLIOTHEK_WARTEN_SEKUNDEN="1", SUCHE_NACHLAUF_SEKUNDEN="4", SUCHE_HOECHSTENS_SEKUNDEN="60"))
        print("Erweiterung: http://127.0.0.1:8790", flush=True)
        server.serve_forever()
    finally:
        demo.kill()
