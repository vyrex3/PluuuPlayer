"""Packt eine IPA so um, dass Signierdienste sie annehmen: python ipa-packen.py <alt> <neu> [Datei mit der Kennung von MyAnimeList]
Die Bibliotheken der Engine kommen schreibgeschützt und mit fremder Unterschrift. Wer neu unterschreibt, muss hineinschreiben können.
Die Kennung darf laut MyAnimeList nicht öffentlich stehen, deshalb kommt sie erst hier dazu und nicht beim Bauen in der Cloud."""
import pathlib
import plistlib
import re
import sys
import zipfile

old, new = sys.argv[1:3]
mal = pathlib.Path(sys.argv[3]).read_text(encoding="utf-8-sig").strip() if len(sys.argv) > 3 else None
if mal is not None and not re.fullmatch("[0-9a-f]{32}", mal):
    raise SystemExit("Das ist keine Kennung von MyAnimeList.")
with zipfile.ZipFile(old) as source, zipfile.ZipFile(new, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as target:
    for info in source.infolist():
        if "/_CodeSignature/" in info.filename:
            continue
        data = source.read(info)
        if mal and re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", info.filename):
            values = plistlib.loads(data)
            values["TrackerClientIDs"]["myAnimeList"] = mal
            data = plistlib.dumps(values, fmt=plistlib.FMT_BINARY)
        mode = info.external_attr >> 16
        copy = zipfile.ZipInfo(info.filename, info.date_time)
        copy.create_system = 3
        copy.compress_type = zipfile.ZIP_STORED if info.is_dir() else zipfile.ZIP_DEFLATED
        # Besitzer darf schreiben, alles andere bleibt.
        copy.external_attr = ((mode | 0o200) << 16) | (info.external_attr & 0xFFFF)
        target.writestr(copy, data)
