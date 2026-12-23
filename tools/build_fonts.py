#!/usr/bin/env python3
"""Make the small Chinese, Japanese and Korean fonts in assets/fonts/.

The full Noto Sans fonts are ~10 MB each; the game only needs the characters in
data/translations.json. Run this after changing translations
(tools/validate_languages.py says when a character is missing):

    pip install fonttools
    python3 tools/build_fonts.py            # downloads Noto Sans TC/JP/KR from Google Fonts' GitHub

Other characters (song titles, names) come from the phone's own fonts.
"""
from __future__ import annotations

import argparse
import json
import sys
import tempfile
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = "https://raw.githubusercontent.com/google/fonts/main/ofl/{folder}/{name}%5Bwght%5D.ttf"
FONTS = {"zh_TW": "NotoSansTC", "ja": "NotoSansJP", "ko": "NotoSansKR"}
KANA = "".join(map(chr, range(0x3041, 0x30FF)))
PUNCTUATION = "、。「」『』（）！？：；，…～・％＋－★●·"


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--from", dest="folder", type=Path, help="folder that already has NotoSansTC.ttf, NotoSansJP.ttf, NotoSansKR.ttf")
    args = ap.parse_args(argv)
    try:
        from fontTools import subset
        from fontTools.ttLib import TTFont
        from fontTools.varLib import instancer
    except ImportError:
        print("Install fonttools first: pip install fonttools", file=sys.stderr)
        return 2
    data = json.loads((ROOT / "data/translations.json").read_text(encoding="utf-8"))
    paths = {l["code"]: ROOT / l["font"][len("res://"):] for l in data["languages"] if l.get("font")}
    with tempfile.TemporaryDirectory() as tmp:
        for code, name in FONTS.items():
            source = args.folder / f"{name}.ttf" if args.folder else Path(tmp) / f"{name}.ttf"
            if not args.folder:
                print(f"Downloading {name}...")
                urllib.request.urlretrieve(SOURCE.format(folder=name.lower(), name=name), source)
            chars = set(PUNCTUATION) | {c for l in data["languages"] for c in l["name"]}
            chars |= {c for text in data["strings"].values() for c in text.get(code, "")}
            chars |= {c for text in data["keep_english"] for c in text}
            if code == "ja":
                chars |= set(KANA)
            font = instancer.instantiateVariableFont(TTFont(source), {"wght": 600})
            options = subset.Options()
            options.layout_features = ["kern", "palt"]
            options.name_IDs = [0, 1, 2, 3, 4, 5, 6, 13, 14]  # Keeps the copyright and licence.
            sub = subset.Subsetter(options)
            sub.populate(unicodes=[ord(c) for c in chars if c.isprintable()])
            sub.subset(font)
            paths[code].parent.mkdir(parents=True, exist_ok=True)
            font.save(paths[code])
            print(f"{paths[code].relative_to(ROOT)}: {paths[code].stat().st_size // 1024} KB, {len(chars)} characters")
    return 0


if __name__ == "__main__":
    sys.exit(main())
