"""Packt eine IPA so um, dass Signierdienste sie annehmen: python ipa-packen.py <alt> <neu>
Die Bibliotheken der Engine kommen schreibgeschützt und mit fremder Unterschrift. Wer neu unterschreibt, muss hineinschreiben können."""
import sys
import zipfile

old, new = sys.argv[1:3]
with zipfile.ZipFile(old) as source, zipfile.ZipFile(new, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as target:
    for info in source.infolist():
        if "/_CodeSignature/" in info.filename:
            continue
        mode = info.external_attr >> 16
        copy = zipfile.ZipInfo(info.filename, info.date_time)
        copy.create_system = 3
        copy.compress_type = zipfile.ZIP_STORED if info.is_dir() else zipfile.ZIP_DEFLATED
        # Besitzer darf schreiben, alles andere bleibt.
        copy.external_attr = ((mode | 0o200) << 16) | (info.external_attr & 0xFFFF)
        target.writestr(copy, source.read(info))
