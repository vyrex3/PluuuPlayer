"""Bedient die App im Emulator über adb: tippt auf Beschriftungen, drückt Tasten der Fernbedienung und macht Bilder."""
import collections
import os
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as xml
from pathlib import Path

PACKAGE = "app.pluuu.player"


def adb(*words, check=True, raw=False, timeout=90):
    result = subprocess.run(["adb", *words], capture_output=True, timeout=timeout)
    if check and result.returncode:
        raise RuntimeError(f"adb {' '.join(words)}: {result.stderr.decode(errors='replace')}")
    return result.stdout if raw else result.stdout.decode(errors="replace")


def shell(command, **options):
    return adb("shell", command, **options)


class Device:
    def __init__(self, output):
        self.output = Path(output)
        self.output.mkdir(parents=True, exist_ok=True)
        self.passed, self.failed = [], []

    def nodes(self):
        """Alles, was die App gerade zeigt, als Liste von (Text, Mitte, ausgewählt)."""
        for _ in range(6):
            answer = shell("rm -f /sdcard/seite.xml; uiautomator dump /sdcard/seite.xml 2>&1", check=False)
            text = shell("cat /sdcard/seite.xml", check=False)
            if text.startswith("<?xml"):
                break
            time.sleep(1)
        else:
            print("    Seite nicht lesbar:", answer.strip()[:200], flush=True)
            # Wer hält Android auf Trab? Ohne eine Sekunde Ruhe liest uiautomator nichts aus.
            events = shell("timeout 5 uiautomator events", check=False)
            kinds = collections.Counter(re.findall(r"EventType: (\w+).*?PackageName: ([\w.]+)", events))
            print("    Ereignisse in fünf Sekunden:", kinds.most_common(5), flush=True)
            print("    " + "\n    ".join(line[:400] for line in events.splitlines()[-3:]), flush=True)
            return []
        found = []
        for node in xml.fromstring(text).iter("node"):
            label = node.get("text") or node.get("content-desc") or node.get("hint")
            if node.get("focused") == "true" and not label and not node.get("class", "").endswith("EditText"):
                # Knöpfe tragen ihre Beschriftung bei Compose auf einer eigenen Ebene darunter.
                label = next((name for below in node.iter("node") if (name := below.get("content-desc") or below.get("text"))), None)
            left, top, right, bottom = map(int, re.findall(r"-?\d+", node.get("bounds")))
            if (label or node.get("class", "").endswith("EditText")) and right > left and bottom > top:
                found.append({"text": label or "", "x": (left + right) // 2, "y": (top + bottom) // 2, "field": node.get("class", "").endswith("EditText"),
                              "focused": node.get("focused") == "true", "bounds": (left, top, right, bottom)})
        return found

    def texts(self):
        return [node["text"] for node in self.nodes()]

    def find(self, wanted, seconds=15, last=False):
        """Sucht erst die genaue Beschriftung, dann eine, die so beginnt."""
        end = time.time() + seconds
        while True:
            nodes = self.nodes()
            for match in (lambda text: text == wanted, lambda text: text.startswith(wanted)):
                hits = [node for node in nodes if match(node["text"])]
                if hits:
                    return hits[-1 if last else 0]
            if time.time() > end:
                raise AssertionError(f"„{wanted}“ nicht gefunden. Zu sehen: {[node['text'] for node in nodes][:40]}")
            time.sleep(0.7)

    def tap(self, wanted, seconds=15, last=False):
        node = self.find(wanted, seconds, last)
        shell(f"input tap {node['x']} {node['y']}")
        time.sleep(1.2)

    def type(self, index, text):
        """Schreibt in das wievielte Textfeld der Seite."""
        for _ in range(8):
            fields = [node for node in self.nodes() if node["field"]]
            if len(fields) > index:
                break
            time.sleep(1)
        else:
            raise AssertionError(f"Es gibt kein {index + 1}. Textfeld.")
        field = fields[index]
        shell(f"input tap {field['x']} {field['y']}")
        time.sleep(1.5)
        self.write(text)

    def write(self, text):
        """Tippt in das ausgewählte Feld und sieht nach, ob alles angekommen ist. Der Emulator verschluckt sonst Zeichen."""
        for _ in range(4):
            for start in range(0, len(text), 4):
                shell(f"input text '{text[start:start + 4]}'")
                time.sleep(0.3)
            time.sleep(1)
            now = next((node["text"] for node in self.nodes() if node["field"] and node["focused"]), "")
            if now == text or now == "•" * len(text):
                return
            shell("input keyevent KEYCODE_MOVE_END; input keyevent " + " ".join(["KEYCODE_DEL"] * (len(now) + 2)))
            time.sleep(0.5)
        raise AssertionError(f"Im Feld steht „{now}“ statt „{text}“.")

    def key(self, *names):
        for name in names:
            shell(f"input keyevent KEYCODE_{name}")
            time.sleep(0.55)

    def swipe(self, x1, y1, x2, y2, milliseconds=300):
        shell(f"input swipe {x1} {y1} {x2} {y2} {milliseconds}")
        time.sleep(1.2)

    def size(self):
        return tuple(map(int, re.findall(r"(\d+)x(\d+)", shell("wm size"))[-1]))

    def shot(self, name):
        (self.output / f"{name}.png").write_bytes(adb("exec-out", "screencap", "-p", raw=True))

    def start(self, *extra):
        shell(f"am start -W -n {PACKAGE}/.MainActivity {' '.join(extra)}")

    def stop(self):
        shell(f"am force-stop {PACKAGE}")

    def is_running(self):
        return bool(shell(f"pidof {PACKAGE}", check=False).strip())

    def player(self):
        """Stand der Wiedergabe laut Android: (läuft, Sekunde)."""
        text = shell("dumpsys media_session", check=False)
        match = re.search(rf"package={PACKAGE}.*?state=PlaybackState {{state=(?:\w+\()?(\d+)\)?, position=(-?\d+)", text, re.S)
        return (match[1] == "3", int(match[2]) / 1000) if match else (False, -1.0)

    def watch(self, seconds=45):
        """Wartet, bis der Film angelaufen ist, und prüft dann über zehn Sekunden, ob die Zeit stetig weitergeht. Android erfährt die Stelle nur alle drei Sekunden."""
        end = time.time() + seconds
        while time.time() < end:
            isPlaying, position = self.player()
            if isPlaying and position > 1:
                break
            time.sleep(1)
        first = self.player()
        time.sleep(10)
        second = self.player()
        assert first[0] and second[1] > first[1] + 5, f"Die Wiedergabe läuft nicht: {first}, {second}"

        if os.environ.get("PLUUU_DAUER") and not getattr(self, "lange_geprueft", False):
            self.lange_geprueft = True
            self.dauertest()

    def dauertest(self):
        """Echte Spielzeit, Bildwechsel und Tonausgabe auf demselben Gerät prüfen."""
        start = time.monotonic()
        def uptime():
            return float(shell("cat /proc/uptime").split()[0])
        base = uptime()
        first = last = self.player()[1]
        problems = []
        samples = int(os.environ["PLUUU_PROBEN"])
        print(f"Dauertest gestartet bei {first:.1f} s", flush=True)
        for n in range(1, samples + 1):
            time.sleep(max(0, start + n * 30 - time.monotonic()))
            assert self.is_running(), "Die App hat sich im Dauertest beendet."
            playing, at = self.player()
            sound = self.has_sound()
            elapsed = time.monotonic() - start
            print(f"Dauertest {n}/{samples} nach {elapsed:.1f} s, Stelle {at:.1f} s, läuft {playing}, Ton {sound}, Gerätezeit {uptime()-base:.1f} s", flush=True)
            if not playing or at <= last or not sound:
                problems.append((n, playing, at, sound))
            if n in (1, 10, 21, samples):
                self.shot(f"Dauer-{n}")
                try:
                    self.moves(6)
                except AssertionError:
                    problems.append((n, "Bild oder Ton fehlt"))
            last = at
        print(f"Tonvergleich AC3, {last-first:.2f} s Film in {elapsed:.2f} s, Zeitstempelfehler bis hier {adb('logcat', '-d', '-v', 'time', check=False).count('Unexpected audio track timestamp discontinuity')}", flush=True)
        assert last - first >= 600, f"Nur {last - first:.1f} Sekunden weitergelaufen."
        assert not problems, f"Auffällige Messungen im Dauertest: {problems}"
        print(f"Dauertest bestanden, {last - first:.1f} Sekunden Film", flush=True)

    def moves(self, seconds=20):
        """Ob sich das Bild bewegt und Ton kommt. Für Sender, denn dort nennt Android keine Stelle."""
        end = time.time() + seconds
        while time.time() < end:
            first = adb("exec-out", "screencap", "-p", raw=True)
            time.sleep(1.5)
            if self.player()[0] and self.has_sound() and first != adb("exec-out", "screencap", "-p", raw=True):
                return
        raise AssertionError("Vom Sender kommt kein Bild oder kein Ton.")

    def has_sound(self):
        """Ob Android gerade Ton von der App bekommt. Ohne passenden Decoder liefe nur das Bild."""
        process = shell(f"pidof {PACKAGE}", check=False).strip()
        if int(shell("getprop ro.build.version.sdk")) < 26:
            # So alte Geräte führen keine Liste der Abspieler. Dort zeigt der Mischer, wer ihm gerade Ton schickt.
            return bool(re.search(rf"\byes\s+{process}\b", shell("dumpsys media.audio_flinger", check=False)))
        return any(f"/{process} " in line and "state:started" in line for line in shell("dumpsys audio", check=False).splitlines())

    def check(self, name, action, is_needed=False):
        """Führt eine Prüfung aus. Schlägt sie fehl, geht es trotzdem weiter, das Bild zeigt den Stand."""
        begin = time.time()
        try:
            action()
            assert self.is_running(), "Die App ist abgestürzt."
            self.passed.append(name)
            print(f"  gut     {name} ({time.time() - begin:.0f} s)", flush=True)
        except Exception as error:
            self.failed.append(name)
            print(f"  FEHLER  {name}: {error}", flush=True)
            try:
                self.shot(f"fehler {len(self.failed)}")
                (self.output / f"fehler {len(self.failed)}.xml").write_text(shell("cat /sdcard/seite.xml", check=False), encoding="utf-8")
            except Exception:
                pass
            if is_needed:
                self.finish()
            # Die nächste Prüfung beginnt wieder auf der Startseite, egal wo diese hängen blieb.
            self.stop()
            self.start()
            time.sleep(5)

    def finish(self):
        log = adb("logcat", "-d", "-v", "time", check=False)
        (self.output / "logcat.txt").write_text(log, encoding="utf-8")
        # Nur die eigenen Abstürze. Im Fernseher-Abbild stürzt eine App von Google selbst ab.
        lines, crashes = log.splitlines(), 0
        for number, line in enumerate(lines):
            own = "FATAL EXCEPTION" in line and any(f"Process: {PACKAGE}" in near for near in lines[number:number + 3])
            if own or f"ANR in {PACKAGE}" in line or "Fatal signal" in line and "pluuu" in line:
                crashes += 1
                print("\n".join(lines[number:number + 25]))
        print(f"{len(self.passed)} gut, {len(self.failed)} Fehler, {crashes} Abstürze")
        sys.exit(1 if self.failed or crashes else 0)
