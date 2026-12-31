"""Richtet „Pluuu Entdecken“ auf einem Ubuntu-Server ein: sudo python3 einrichten.py

Legt drei Dateien an, startet den Dienst und gibt ihn nur im eigenen Tailscale-Netz frei. An Jellyfin, Seerr, Radarr und Sonarr ändert es nichts.
Noch einmal ausführen schadet nicht: Eingetragene Schlüssel bleiben. Entfernen: sudo python3 einrichten.py --entfernen
"""
import getpass
import json
import os
import pathlib
import shutil
import subprocess
import sys
import time
import urllib.error
import urllib.request
import xml.etree.ElementTree as xml

HERE = pathlib.Path(__file__).resolve().parent
PROGRAM, SECRETS, UNIT = pathlib.Path("/opt/pluuu-entdecken/pluuu_entdecken.py"), pathlib.Path("/etc/pluuu-entdecken.env"), pathlib.Path("/etc/systemd/system/pluuu-entdecken.service")
# Name, Weg ohne Anmeldung, Weg mit Schlüssel, Pflicht
SERVICES = [("JELLYFIN", "/System/Info/Public", None, True), ("SEERR", "/api/v1/status", "/api/v1/auth/me", True), ("RADARR", "/ping", "/api/v3/system/status", False), ("SONARR", "/ping", "/api/v3/system/status", False)]


def ask(url, key=None):
    """Antwortcode, 0 ohne Verbindung. Folgt keiner Weiterleitung, damit der Schlüssel nirgends anders landet."""
    class Stay(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, *_):
            return None
    try:
        request = urllib.request.Request(url, headers={"X-Api-Key": key} if key else {})
        with urllib.request.build_opener(Stay).open(request, timeout=10) as answer:
            return answer.status
    except urllib.error.HTTPError as error:
        return error.code
    except (OSError, ValueError):
        return 0


def is_fetcher(url):
    """Ob dort der Abrufdienst antwortet, der auf Suchen in Jellyfin reagiert."""
    try:
        with urllib.request.urlopen(url + "/bereit", timeout=10) as answer:
            return {"pruefung", "katalog"} <= set(json.loads(answer.read(100_000)))
    except (OSError, ValueError, TypeError):
        return False


def read(text):
    """Einstellungen aus einer Datei mit NAME=Wert."""
    pairs = (line.split("=", 1) for line in text.splitlines() if "=" in line and not line.lstrip().startswith("#"))
    return {name.strip(): value.strip() for name, value in pairs}


def fill(template, values):
    """Dieselbe Datei mit neuen Werten, Erklärungen bleiben stehen."""
    lines = []
    for line in template.splitlines():
        name = line.split("=", 1)[0].strip()
        lines.append(f"{name}={values[name]}" if "=" in line and not line.lstrip().startswith("#") and name in values else line)
    return "\n".join(lines) + "\n"


def address(name, path, now, isNeeded):
    """Adresse, unter der ein Dienst antwortet. Leer, wenn es ihn nicht gibt."""
    while True:
        if now and ask(now.rstrip("/") + path) in range(200, 400):
            print(f"  gefunden  {name.title()} unter {now}")
            return now.rstrip("/")
        print(f"  {name.title()} antwortet nicht unter {now or '(keine Adresse)'}.")
        now = input(f"  Adresse von {name.title()} auf diesem Server, z. B. http://127.0.0.1:8096{'' if isNeeded else ' (Enter: weglassen)'}: ").strip()
        if not now and not isNeeded:
            return ""


def secret(name, url, path, now):
    """Schlüssel, den der Dienst annimmt. Beim Tippen bleibt er unsichtbar."""
    key = now
    while True:
        if key:
            status = ask(url + path, key)
            if status == 200:
                print(f"  gut       {name.title()} nimmt den Schlüssel an")
                return key
            print(f"  {name.title()} lehnt den Schlüssel ab (Antwort {status}).")
        key = getpass.getpass(f"  API-Schlüssel von {name.title()} einfügen (bleibt unsichtbar), dann Enter: ").strip()


def stored():
    """Schlüssel aus den Einstellungen, die Seerr, Radarr und Sonarr auf diesem Server selbst angelegt haben. Nur lesend."""
    folders = [pathlib.Path("/var/lib") / name for name in ("radarr", "sonarr")]
    if shutil.which("docker"):
        ids = run("docker", "ps", "-q", isQuiet=True).split()
        found = json.loads(run("docker", "inspect", *ids, isQuiet=True) or "[]") if ids else []
        folders += [pathlib.Path(mount["Source"]) for container in found for mount in container.get("Mounts", []) if mount.get("Destination") in ("/config", "/app/config")]
    keys = {}
    for folder in folders:
        try:
            if (file := folder / "config.xml").is_file():
                root = xml.fromstring(file.read_text(encoding="utf-8-sig"))
                name = {"7878": "RADARR", "8989": "SONARR"}.get((root.findtext("Port") or "").strip())
                if name and (key := (root.findtext("ApiKey") or "").strip()):
                    keys.setdefault(name, key)
            if (file := folder / "settings.json").is_file():
                key = (json.loads(file.read_text(encoding="utf-8")).get("main") or {}).get("apiKey")
                if key:
                    keys.setdefault("SEERR", key)
        except (OSError, ValueError, AttributeError, xml.ParseError):
            continue
    return keys


def run(*words, isQuiet=False):
    result = subprocess.run(words, capture_output=True, text=True)
    if result.returncode and not isQuiet:
        raise SystemExit(f"„{' '.join(words)}“ ist fehlgeschlagen:\n{result.stderr or result.stdout}")
    return result.stdout


def remove():
    run("tailscale", "serve", "--https=8790", "off", isQuiet=True)
    run("systemctl", "disable", "--now", "pluuu-entdecken", isQuiet=True)
    for path in (PROGRAM, SECRETS, UNIT):
        path.unlink(missing_ok=True)
    if PROGRAM.parent.is_dir() and not any(PROGRAM.parent.iterdir()):
        PROGRAM.parent.rmdir()
    run("systemctl", "daemon-reload")
    print("Entfernt.")


def main():
    if sys.version_info < (3, 10):
        raise SystemExit("Python ist zu alt, nötig ist 3.10.")
    if os.geteuid():
        raise SystemExit("Bitte mit sudo starten: sudo python3 einrichten.py")
    if "--entfernen" in sys.argv:
        return remove()
    if not shutil.which("tailscale"):
        raise SystemExit("Tailscale ist auf diesem Server nicht installiert.")
    template = (HERE / "entdecken.env.beispiel").read_text(encoding="utf-8")
    values = read(template) | (read(SECRETS.read_text(encoding="utf-8")) if SECRETS.exists() else {})
    # Ein anderes Programm auf dem Anschluss bleibt unberührt.
    if ask("http://127.0.0.1:8790/api/v1/capabilities") and not UNIT.exists():
        raise SystemExit("An Anschluss 8790 läuft schon etwas anderes. Es ist nichts geändert.")
    served = run("tailscale", "serve", "status", "--json", isQuiet=True)
    taken = (json.loads(served) if served.strip().startswith("{") else {}).get("Web") or {}
    # Welcher Anschluss im Tailnet auf dem Server wohin führt. Oft liegt Jellyfin dort woanders, manchmal mit einem Dienst davor, der auf Suchen reagiert.
    behind = {host.rsplit(":", 1)[-1]: site.get("Handlers", {}).get("/", {}).get("Proxy") or "?" for host, site in taken.items()}
    if behind.get("8790", "http://127.0.0.1:8790") != "http://127.0.0.1:8790":
        raise SystemExit("Tailscale gibt Anschluss 8790 schon für etwas anderes frei. Es ist nichts geändert.")

    if not SECRETS.exists():
        for name, port in (("JELLYFIN", "8096"), ("SEERR", "5055"), ("RADARR", "7878"), ("SONARR", "8989")):
            if behind.get(port, "").startswith("http://"):
                values[f"{name}_URL"] = behind[port]

    if not values.get("ABRUF_URL") and (url := behind.get("8686", "")).startswith("http://") and is_fetcher(url):
        values["ABRUF_URL"] = url
        print(f"Abrufdienst gefunden unter {url}. Er sucht und prüft die Quellen.")
    if not all(values.get(f"{name}_KEY") for name in ("SEERR", "RADARR", "SONARR")):
        print("Die Schlüssel von Seerr, Radarr und Sonarr liegen schon auf diesem Server. Die Erweiterung braucht sie und zeigt sie nirgends an.")
        if input("Enter: vorhandene Schlüssel übernehmen.  n und Enter: selbst eingeben. ").strip().lower() in ("", "j", "ja"):
            for name, key in stored().items():
                values[f"{name}_KEY"] = values.get(f"{name}_KEY") or key

    print("1. Dienste suchen und Schlüssel prüfen")
    for name, path, private, isNeeded in SERVICES:
        url = values[f"{name}_URL"] = address(name, path, values.get(f"{name}_URL"), isNeeded)
        if private:
            values[f"{name}_KEY"] = secret(name, url, private, values.get(f"{name}_KEY")) if url else ""

    print("2. Dateien anlegen")
    PROGRAM.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(HERE / PROGRAM.name, PROGRAM)
    PROGRAM.chmod(0o644)
    # Erst die Rechte, dann der Inhalt: Die Schlüssel sind nie für andere lesbar.
    with os.fdopen(os.open(SECRETS, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as file:
        os.fchmod(file.fileno(), 0o600)
        file.write(fill(template, values))
    shutil.copyfile(HERE / UNIT.name, UNIT)

    print("3. Dienst starten")
    run("systemctl", "daemon-reload")
    run("systemctl", "enable", "pluuu-entdecken")
    run("systemctl", "restart", "pluuu-entdecken")
    for _ in range(20):
        if ask("http://127.0.0.1:8790/api/v1/capabilities") == 401:
            break
        time.sleep(0.5)
    else:
        raise SystemExit("Der Dienst antwortet nicht. Den Grund zeigt: journalctl -u pluuu-entdecken -n 30")

    print("4. Im eigenen Tailscale-Netz freigeben")
    run("tailscale", "serve", "--bg", "--https=8790", "http://127.0.0.1:8790")
    print("\nFertig. In der App: Einstellungen, Jellyfin, Servererweiterung, „Übernehmen und prüfen“. Das Feld bleibt leer.")


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, EOFError):
        raise SystemExit("\nAbgebrochen.")
