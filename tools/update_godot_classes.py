#!/usr/bin/env python3
"""Regenerate tools/godot_classes.json.gz from a Godot editor binary.

The validators use it to know engine classes, their parents, properties, signals and
methods. Run it again after upgrading Godot:

    python3 tools/update_godot_classes.py --godot /path/to/Godot_v4.x
    python3 tools/update_godot_classes.py --api extension_api.json   # an existing dump
"""
from __future__ import annotations

import argparse
import gzip
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

OUT = Path(__file__).resolve().parent / "godot_classes.json.gz"


def build(api: dict) -> dict:
    classes = {}
    for c in api["classes"]:
        classes[c["name"]] = {
            "p": c.get("inherits", ""),
            "i": bool(c.get("is_instantiable", False)),
            "props": sorted({p["name"] for p in c.get("properties", [])}),
            "sig": sorted({s["name"] for s in c.get("signals", [])}),
            "m": sorted({m["name"] for m in c.get("methods", [])}),
            "c": sorted({k["name"] for k in c.get("constants", [])}
                        | {e["name"] for e in c.get("enums", [])}
                        | {v["name"] for e in c.get("enums", []) for v in e.get("values", [])}),
        }
    return {
        "godot_version": api["header"]["version_full_name"],
        "classes": classes,
        "singletons": sorted(s["name"] for s in api.get("singletons", [])),
        "builtin_types": sorted(b["name"] for b in api.get("builtin_classes", [])),
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--godot", help="Godot editor binary (runs --dump-extension-api)")
    group.add_argument("--api", help="existing extension_api.json")
    parser.add_argument("--out", default=str(OUT))
    args = parser.parse_args()
    if args.api:
        api = json.loads(Path(args.api).read_text(encoding="utf-8"))
    else:
        with tempfile.TemporaryDirectory() as tmp:
            subprocess.run([args.godot, "--headless", "--dump-extension-api"], cwd=tmp, check=True,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=300)
            api = json.loads((Path(tmp) / "extension_api.json").read_text(encoding="utf-8"))
    db = build(api)
    with gzip.open(args.out, "wt", encoding="utf-8") as f:
        json.dump(db, f, separators=(",", ":"), sort_keys=True)
    print(f"wrote {args.out}: {len(db['classes'])} classes from {db['godot_version']} "
          f"({os.path.getsize(args.out) // 1024} KB)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
