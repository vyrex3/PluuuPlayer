"""Führt einrichten.py auf einem frischen Ubuntu wirklich aus, nur für die Cloud. Tailscale und die vier Dienste sind nachgespielt."""
import http.server
import os
import pathlib
import pty
import subprocess
import sys
import threading
import urllib.error
import urllib.request

KEYS = {5055: "seerr-geheim", 7878: "radarr-geheim", 8989: "sonarr-geheim"}
OPEN = {18686: "/bereit", 8096: "/System/Info/Public", 18096: "/System/Info/Public", 5055: "/api/v1/status", 7878: "/ping", 8989: "/ping"}
STUB = """#!/bin/sh
echo "$@" >> /tmp/tailscale.txt
[ "$2 $3" = "status --json" ] && cat /tmp/serve.json 2> /dev/null
exit 0
"""


class Service(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        port = self.server.server_port
        good = self.path == OPEN[port] or self.headers.get("X-Api-Key") == KEYS.get(port, "-")
        self.send_response(200 if good else 401)
        self.end_headers()
        self.wfile.write(b'{"pruefung":0,"katalog":3}')

    def log_message(self, *_):
        pass


def setup(replies, *words):
    """Startet das Programm an einem Terminal und antwortet auf jede Frage."""
    pid, terminal = pty.fork()
    if not pid:
        os.execvp("sudo", ["sudo", sys.executable, "einrichten.py", *words])
    seen, text, waiting = "", "", list(replies)
    while True:
        try:
            part = os.read(terminal, 4096).decode(errors="replace")
        except OSError:
            break
        if not part:
            break
        seen, text = seen + part, text + part
        if waiting and waiting[0][0] in text:
            text = text.split(waiting[0][0], 1)[1]
            threading.Event().wait(0.3)
            os.write(terminal, waiting.pop(0)[1].encode() + b"\n")
    code = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
    print(seen, f"-> {code}", flush=True)
    assert not waiting, f"Nie gefragt: {waiting}"
    return code, seen


def shell(command):
    return subprocess.run(command, shell=True, capture_output=True, text=True).stdout.strip()


def answer():
    try:
        return urllib.request.urlopen("http://127.0.0.1:8790/api/v1/capabilities", timeout=5).status
    except urllib.error.HTTPError as error:
        return error.code
    except OSError:
        return 0


for port in OPEN:
    threading.Thread(target=http.server.ThreadingHTTPServer(("127.0.0.1", port), Service).serve_forever, daemon=True).start()
pathlib.Path("/tmp/tailscale").write_text(STUB)
shell("sudo install -m 755 /tmp/tailscale /usr/local/bin/tailscale")

# Wie auf einem echten Server: Vor Jellyfin sitzt ein anderer Dienst, und nur über ihn findet die Suche etwas.
pathlib.Path("/tmp/serve.json").write_text('{"Web":{"server.example:8096":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:18096"}}},"server.example:8686":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:18686"}}},"server.example:8444":{"Handlers":{"/":{"Proxy":"unix:/opt/etwas.sock"}}},"server.example:443":{"Handlers":{"/":{"Path":"/var/www"}}}}}')
code, seen = setup([("vorhandene Schlüssel übernehmen", "n"), ("Schlüssel von Seerr", "falsch"), ("Schlüssel von Seerr", KEYS[5055]), ("Schlüssel von Radarr", KEYS[7878]), ("Schlüssel von Sonarr", KEYS[8989])])
assert "Jellyfin unter http://127.0.0.1:18096" in seen, "Nicht der Weg, den auch die App nimmt."
assert code == 0 and "Fertig." in seen and "lehnt den Schlüssel ab" in seen
assert not any(key in seen for key in KEYS.values()), "Ein Schlüssel steht auf dem Bildschirm."
assert answer() == 401, "Der Dienst läuft nicht."
assert shell("sudo grep ^ABRUF_URL /etc/pluuu-entdecken.env") == "ABRUF_URL=http://127.0.0.1:18686"
assert shell("sudo stat -c '%a %U' /etc/pluuu-entdecken.env") == "600 root"
assert not any(shell(f"sudo journalctl -u pluuu-entdecken | grep {key}") for key in KEYS.values()), "Ein Schlüssel steht im Protokoll."
assert "serve --bg --https=8790 http://127.0.0.1:8790" in pathlib.Path("/tmp/tailscale.txt").read_text()

code, seen = setup([])
assert "Jellyfin unter http://127.0.0.1:18096" in seen
assert code == 0 and seen.count("nimmt den Schlüssel an") == 3, "Beim zweiten Mal fragt es noch einmal."
assert setup([], "--entfernen")[0] == 0 and answer() == 0
assert not shell("sudo ls /etc/pluuu-entdecken.env /opt/pluuu-entdecken /etc/systemd/system/pluuu-entdecken.service 2> /dev/null")

# Ein Druck auf Enter reicht, wenn die Dienste in Docker laufen. Sonarr fehlt dort, danach fragt es wie bisher.
for name, file, text in (("seerr", "settings.json", '{"main":{"apiKey":"seerr-geheim"}}'), ("radarr", "config.xml", "<Config><Port>7878</Port><ApiKey>radarr-geheim</ApiKey></Config>"), ("fremd", "config.xml", "<kaputt")):
    pathlib.Path(f"/tmp/{name}").mkdir(exist_ok=True)
    pathlib.Path(f"/tmp/{name}/{file}").write_text(text)
pathlib.Path("/tmp/docker").write_text('''#!/bin/sh
[ "$1" = ps ] && echo a && exit 0
echo '[{"Mounts":[{"Source":"/tmp/fremd","Destination":"/config"},{"Source":"/tmp/radarr","Destination":"/config"}]},{"Mounts":[{"Source":"/tmp/seerr","Destination":"/app/config"}]}]'
''')
shell("sudo install -m 755 /tmp/docker /usr/local/bin/docker")
code, seen = setup([("vorhandene Schlüssel übernehmen", ""), ("Schlüssel von Sonarr", KEYS[8989])])
assert code == 0 and seen.count("nimmt den Schlüssel an") == 3 and answer() == 401
assert not any(key in seen for key in KEYS.values()), "Ein Schlüssel steht auf dem Bildschirm."
assert setup([], "--entfernen")[0] == 0

pathlib.Path("/tmp/serve.json").write_text('{"Web":{"server.example:8790":{"Handlers":{"/":{"Proxy":"http://127.0.0.1:3000"}}}}}')
code, seen = setup([])
assert code and "schon für etwas anderes" in seen and not shell("sudo ls /etc/pluuu-entdecken.env 2> /dev/null"), "Eine fremde Freigabe wäre überschrieben."
print("Alles bestanden")
