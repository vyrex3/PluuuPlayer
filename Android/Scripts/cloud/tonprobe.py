"""Vergleicht Zeitstempel im Testvideo mit der Länge des decodierten Tons."""
from pathlib import Path
import re
import subprocess
import sys


def measure(path):
    command = ["ffmpeg", "-nostdin", "-nostats", "-i", path, "-map", "0:a:0", "-af", "ashowinfo", "-f", "null", "-"]
    pattern = re.compile(r"pts_time:\s*(\S+).*?rate:\s*(\d+)\s+nb_samples:\s*(\d+)")
    decoded = peak = 0.0
    start = None
    marks = [26, 52, 78, 89, 540, 659]
    with subprocess.Popen(command, stderr=subprocess.PIPE, text=True, errors="replace") as job:
        for line in job.stderr:
            found = pattern.search(line)
            if not found:
                continue
            at, rate, count = map(float, found.groups())
            if start is None:
                start = at
            delta = at - start - decoded
            peak = max(peak, abs(delta))
            if marks and at >= marks[0]:
                print(f"Tondatei {Path(path).name} bei {marks.pop(0)} s, Zeitstempel minus Ton {delta*1000:.1f} ms")
            decoded += count / rate
    print(f"Tondatei {Path(path).name} FFmpeg Status {job.returncode}, Ton {decoded:.2f} s, größte Abweichung {peak*1000:.1f} ms")


for source in sys.argv[1:]:
    measure(source)
