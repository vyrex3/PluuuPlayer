"""Zeichnet das Apple-TV-Symbol und das Banner für den Startbildschirm und legt sie in IconTV.xcassets ab.

Aufruf unter Windows: python Scripts/appletv-icon.py   (braucht nur Microsoft Edge zum Zeichnen)
Das Symbol besteht aus drei Ebenen (Strahlen, Körper, Gesicht). tvOS bewegt sie bei der Auswahl gegeneinander.
"""
import json
import math
import shutil
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CATALOG = ROOT / "IconTV.xcassets"
EDGE = r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"
INK = "#1B0A2C"
INFO = {"author": "xcode", "version": 1}
JOBS = []

# Pluuu, Koordinaten wie im iPhone-Symbol (1024 x 1024).
BODY = (
    "M512 250 C 590 228 690 238 762 300 C 832 360 870 450 870 545 C 870 750 720 903 512 903 "
    "C 304 903 154 750 154 545 C 154 450 192 360 262 300 C 334 238 434 228 512 250 Z"
)
SHADOW = f'<path d="{BODY}" transform="translate(20 35)" fill="{INK}" stroke="{INK}" stroke-width="30"/>'
FIGURE = f"""
<clipPath id="b"><path d="{BODY}"/></clipPath>
<path d="M556 187 C 622 86 730 88 800 138 C 752 244 640 240 556 187 Z" fill="#4CDD66" stroke="{INK}" stroke-width="30" stroke-linejoin="round"/>
<path d="M566 188 L762 146" stroke="{INK}" stroke-width="14" stroke-linecap="round"/>
<path d="M513 250 C 508 190 526 146 566 112" stroke="{INK}" stroke-width="58" stroke-linecap="round" fill="none"/>
<path d="M513 250 C 508 190 526 146 566 112" stroke="#8B5A2B" stroke-width="26" stroke-linecap="round" fill="none"/>
<path d="{BODY}" fill="#7B3FF2"/>
<g clip-path="url(#b)">
  <path d="M190 684 C 300 800 420 814 512 814 C 690 812 812 720 838 560 C 850 760 700 886 512 886 C 340 886 230 800 190 684 Z" fill="#5B21C8"/>
  <path d="M452 270 C 300 258 186 390 186 530 C 186 580 204 606 236 601 C 240 430 300 310 452 270 Z" fill="#A67CFF"/>
</g>
<path d="{BODY}" fill="none" stroke="{INK}" stroke-width="30" stroke-linejoin="round"/>"""
FACE = f"""
<g fill="#FF5FA2"><ellipse cx="270" cy="622" rx="50" ry="30"/><ellipse cx="754" cy="622" rx="50" ry="30"/></g>
<g fill="#fff" stroke="{INK}" stroke-width="24"><ellipse cx="372" cy="470" rx="96" ry="112"/><ellipse cx="652" cy="470" rx="96" ry="112"/></g>
<g fill="{INK}"><ellipse cx="398" cy="488" rx="48" ry="60"/><ellipse cx="626" cy="488" rx="48" ry="60"/></g>
<g fill="#fff"><circle cx="416" cy="462" r="19"/><circle cx="644" cy="462" r="19"/></g>
<path d="M448 620 C 448 602 458 598 474 607 L 626 696 C 644 707 644 724 626 734 L 474 822 C 458 831 448 828 448 810 Z"
  fill="#FFD23F" stroke="{INK}" stroke-width="28" stroke-linejoin="round"/>
<rect x="468" y="644" width="16" height="80" rx="8" fill="#FFF1B0"/>"""


def rays(width, height, x, y, count=16):
    """Strahlen und Rasterpunkte des iPhone-Symbols in jedem Format. Zum Rand hin werden die Punkte größer."""
    parts = [f'<rect width="{width}" height="{height}" fill="#FFD84D"/>']
    far = math.hypot(width, height)
    for index in range(count):
        points = [(x, y)]
        for turn in (index * 2, index * 2 + 1):
            angle = math.pi / count * turn + 0.11
            points.append((x + far * math.cos(angle), y + far * math.sin(angle)))
        parts.append('<path fill="#FFC422" d="M' + " L".join(f"{a:.1f} {b:.1f}" for a, b in points) + ' Z"/>')
    step = height / 15
    for row in range(17):
        for column in range(int(width / step / 2) + 2):
            a, b = (column * 2 + row % 2) * step, row * step
            distance = math.hypot(a / width * 2 - 1, b / height * 2 - 1) / math.sqrt(2)
            size = max(0, (distance - 0.55) / 0.45) * step * 0.16
            if size > 0.4:
                parts.append(f'<circle cx="{a:.1f}" cy="{b:.1f}" r="{size:.2f}" fill="#FF7A1A"/>')
    return "".join(parts)


def pluuu(content, x, y, height):
    """Setzt Pluuu mit seiner Mitte auf x, y."""
    scale = height / 870
    return f'<g transform="translate({x - 522 * scale:.2f} {y - 518 * scale:.2f}) scale({scale:.4f})">{content}</g>'


def lettering(text, x, y, size, color):
    """Schrift mit runden Ecken, dicker Kontur und hartem Schatten wie in der App."""
    def layer(fill, width, shift=0):
        return (
            f'<text x="{x}" y="{y + shift}" font-family="Segoe UI Black" font-size="{size}" fill="{fill}" stroke="{fill}" '
            f'stroke-width="{width}" stroke-linejoin="round">{text}</text>'
        )
    return layer(INK, size * 0.24, size * 0.07) + layer(INK, size * 0.24) + layer(color, size * 0.035)


def banner(width):
    middle = width / 2
    return (
        rays(width, 720, middle - 420, 370, 20)
        + pluuu(SHADOW + FIGURE + FACE, middle - 420, 362, 520)
        + lettering("Pluuu", middle - 70, 350, 250, "#FFFFFF")
        + lettering("Player", middle - 66, 545, 180, "#A67CFF")
    )


def render(content, width, height, target, scale):
    """Edge zeichnet die Grafik in der Zielgröße. Was nicht gefüllt ist, bleibt durchsichtig."""
    target.parent.mkdir(parents=True, exist_ok=True)
    w, h = round(width * scale), round(height * scale)
    svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {width} {height}">{content}</svg>'
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as folder:
        page = Path(folder) / "bild.html"
        page.write_text(f'<meta charset="utf-8"><style>body{{margin:0}}svg{{display:block}}</style>{svg}', encoding="utf-8")
        subprocess.run([
            EDGE, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--no-first-run", f"--user-data-dir={folder}/edge",
            "--force-device-scale-factor=1", "--default-background-color=00000000", f"--window-size={w},{h}",
            f"--screenshot={target}", page.as_uri(),
        ], check=True, capture_output=True, timeout=60)


def write(folder, content):
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "Contents.json").write_text(json.dumps({**content, "info": INFO}, indent=2) + "\n", encoding="utf-8")


def image_set(folder, content, width, height, scales):
    images = []
    for name, factor in scales.items():
        JOBS.append((content, width, height, folder / f"{name}.png", factor))
        images.append({"filename": f"{name}.png", "idiom": "tv", "scale": name})
    write(folder, {"images": images})


def main():
    shutil.rmtree(CATALOG, ignore_errors=True)
    write(CATALOG, {})
    brand = CATALOG / "AppIconTV.brandassets"
    layers = {
        "Front": pluuu(FACE, 640, 392, 620),
        "Middle": pluuu(SHADOW + FIGURE, 640, 392, 620),
        "Back": rays(1280, 768, 640, 392),
    }
    # Klein für den Startbildschirm, groß für den App Store.
    for stack, scales in {"App Icon": {"1x": 400 / 1280, "2x": 800 / 1280}, "App Icon Store": {"1x": 1}}.items():
        folder = brand / f"{stack}.imagestack"
        write(folder, {"layers": [{"filename": f"{name}.imagestacklayer"} for name in layers]})
        for name, content in layers.items():
            write(folder / f"{name}.imagestacklayer", {})
            image_set(folder / f"{name}.imagestacklayer" / "Content.imageset", content, 1280, 768, scales)
    image_set(brand / "Top Shelf.imageset", banner(1920), 1920, 720, {"1x": 1, "2x": 2})
    image_set(brand / "Top Shelf Wide.imageset", banner(2320), 2320, 720, {"1x": 1, "2x": 2})
    write(brand, {"assets": [
        {"filename": "App Icon Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"},
        {"filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"},
        {"filename": "Top Shelf Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"},
        {"filename": "Top Shelf.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"},
    ]})
    with ThreadPoolExecutor(4) as pool:
        list(pool.map(lambda job: render(*job), JOBS))


if __name__ == "__main__":
    main()
