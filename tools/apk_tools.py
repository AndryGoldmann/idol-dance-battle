"""Reads what matters from an Android .apk or .aar without the Android SDK."""
from __future__ import annotations

import io
import struct
import zipfile
from pathlib import Path


def manifest_strings(axml: bytes) -> set[str]:
    """Every string in a compiled AndroidManifest.xml (permissions, class names, ...)."""
    if len(axml) < 36 or struct.unpack_from("<H", axml, 8)[0] != 0x0001:
        return set()
    base = 8
    count, _, flags, start = struct.unpack_from("<IIII", axml, base + 8)
    utf8 = bool(flags & 0x100)
    out: set[str] = set()
    for i in range(count):
        p = base + start + struct.unpack_from("<I", axml, base + 28 + i * 4)[0]
        try:
            if utf8:
                p += 2 if axml[p] & 0x80 else 1            # Length in characters.
                n = axml[p]
                p += 1
                if n & 0x80:
                    n = (n & 0x7F) << 8 | axml[p]
                    p += 1
                out.add(axml[p:p + n].decode("utf-8", "replace"))
            else:
                n = struct.unpack_from("<H", axml, p)[0]
                p += 2
                if n & 0x8000:
                    n = (n & 0x7FFF) << 16 | struct.unpack_from("<H", axml, p)[0]
                    p += 2
                out.add(axml[p:p + n * 2].decode("utf-16-le", "replace"))
        except (IndexError, struct.error):
            continue
    return out


def elf_page_size(data: bytes) -> int:
    """Smallest alignment of a 64-bit library's loadable parts (Google Play wants 16384)."""
    if data[:5] != b"\x7fELF\x02":
        return 0
    offset = struct.unpack_from("<Q", data, 32)[0]
    size, count = struct.unpack_from("<HH", data, 54)
    aligns = [struct.unpack_from("<Q", data, offset + i * size + 48)[0] for i in range(count)
              if struct.unpack_from("<I", data, offset + i * size)[0] == 1]
    return min(aligns, default=0)


class Apk:
    def __init__(self, path: Path):
        self.path = path
        self.zip = zipfile.ZipFile(path)
        self.info = {i.filename: i for i in self.zip.infolist()}
        self.names = set(self.info)

    def read(self, name: str) -> bytes:
        return self.zip.read(name)

    def is_stored(self, name: str) -> bool:
        return self.info[name].compress_type == zipfile.ZIP_STORED

    def asset(self, rel: str) -> str | None:
        """Entry that serves res://rel in the exported game (scripts and imports are renamed)."""
        for suffix in ("", ".remap", ".import"):
            if f"assets/{rel}{suffix}" in self.names:
                return f"assets/{rel}{suffix}"
        if rel.endswith(".gd") and f"assets/{rel}c" in self.names:
            return f"assets/{rel}c"
        return None

    def dex(self) -> bytes:
        return b"".join(self.read(n) for n in sorted(self.names) if n.startswith("classes") and n.endswith(".dex"))

    def extract_assets(self, out: Path) -> int:
        """Unpacks the game (assets/) into a folder that Godot can run with --path."""
        n = 0
        root = out.resolve()
        for name in self.names:
            if not name.startswith("assets/") or name.endswith("/"):
                continue
            target = (root / name[len("assets/"):]).resolve()
            if root not in target.parents:  # Never write outside the folder.
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(self.read(name))
            n += 1
        return n


def aar_classes(aar: Path) -> dict[str, bytes]:
    """class path -> bytecode of the classes in an .aar."""
    with zipfile.ZipFile(aar) as z:
        if "classes.jar" not in z.namelist():
            return {}
        with zipfile.ZipFile(io.BytesIO(z.read("classes.jar"))) as jar:
            return {n: jar.read(n) for n in jar.namelist() if n.endswith(".class")}


def add_common_args(parser) -> None:
    parser.add_argument("project", nargs="?", default=None, help="project directory (default: auto-detect)")
    parser.add_argument("--json", action="store_true", help="machine-readable output")
    parser.add_argument("--strict", action="store_true", help="treat warnings as errors")
    parser.add_argument("--verbose", action="store_true", help="also show notes")


def open_project(arg: str | None):
    from godot_files import GodotProject, find_project_root
    root = Path(arg) if arg else find_project_root(Path.cwd()) or find_project_root(Path(__file__).parent)
    if root is None or not (root / "project.godot").exists():
        raise SystemExit("No project.godot found. Pass the project directory.")
    return GodotProject(root)


def open_apk(path: str | None, report, code: str) -> Apk | None:
    if not path:
        return None
    try:
        return Apk(Path(path))
    except (OSError, zipfile.BadZipFile) as e:
        report.error(code, path, 0, f"can't read the APK: {e}")
        return None


def finish(report, title: str, args) -> int:
    print(report.to_json()) if args.json else report.print(title, verbose=args.verbose)
    return report.exit_code(args.strict)
