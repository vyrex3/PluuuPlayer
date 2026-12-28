"""Zeichnet App-Symbol und Fernseher-Banner für Android mit den Formen aus Scripts/appletv-icon.py.

Aufruf unter Windows: python Android/Scripts/symbol.py   (braucht nur Microsoft Edge zum Zeichnen)
"""
import importlib.util
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
RES = ROOT / "Android" / "app" / "src" / "main" / "res"
spec = importlib.util.spec_from_file_location("apple", ROOT / "Scripts" / "appletv-icon.py")
apple = importlib.util.module_from_spec(spec)
spec.loader.exec_module(apple)

figure = apple.SHADOW + apple.FIGURE + apple.FACE
# Vom Vordergrund ist nur die Mitte sicher zu sehen, den Rest schneidet jedes Gerät anders zu.
apple.render(apple.pluuu(figure, 512, 520, 590), 1024, 1024, RES / "mipmap-xxxhdpi" / "symbol_vorn.png", 432 / 1024)
apple.render(apple.rays(1024, 1024, 512, 520), 1024, 1024, RES / "mipmap-xxxhdpi" / "symbol_hinten.png", 432 / 1024)
apple.render(apple.rays(1024, 1024, 512, 540) + apple.pluuu(figure, 512, 512, 870), 1024, 1024, RES / "mipmap-xxxhdpi" / "symbol.png", 192 / 1024)
banner = (
    apple.rays(1600, 900, 380, 460, 20) + apple.pluuu(figure, 380, 452, 560)
    + apple.lettering("Pluuu", 730, 440, 265, "#FFFFFF") + apple.lettering("Player", 734, 650, 195, "#A67CFF")
)
apple.render(banner, 1600, 900, RES / "drawable-xhdpi" / "banner.png", 640 / 1600)
