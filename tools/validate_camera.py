#!/usr/bin/env python3
"""Check the camera and video tracking chain: GDScript <-> Kotlin plugin <-> AAR <-> APK.

These parts are compiled separately, so a mismatch only shows up on a phone, as a black camera
view or a frozen skeleton.

  C001  the game calls a plugin method that doesn't exist, isn't marked @UsedByGodot, or takes
        a different number of arguments
  C002  the game listens to a plugin signal that doesn't exist, or its handler takes a different
        number of arguments; a plugin signal that isn't registered
  C003  bone packet: size, joint order or header differ between game, plugin and PC tools
  C004  mirroring: x must be flipped exactly once on the way into the game
  C005  AndroidManifest: camera/recorder permission, service or plugin registration missing
  C006  AAR missing, or older than the Kotlin code (rebuild with ./gradlew assemble)
  C007  pose model missing from the AAR
  C008  camera image: rows/bytes-per-pixel handling or size check missing            (warning)
  C010  --apk: plugin, model, native library or permission missing from the APK
  C012  AdMob IDs: a debug AAR or debuggable APK must only have Google's test IDs, a release one only
        the game's own (a developer who watches real ads can lose the AdMob account)
  C011  --apk: native library built for 4 KB memory pages (Google Play wants 16 KB)   (warning)

Usage:
    python3 tools/validate_camera.py [PROJECT_DIR] [--apk game.apk] [--json] [--strict] [--verbose]
Exit code: 0 = no errors (warnings allowed unless --strict), 1 = errors found.
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path
from typing import Optional

sys.path.insert(0, str(Path(__file__).resolve().parent))
from apk_tools import (Apk, aar_classes, add_common_args, elf_page_size, finish, manifest_strings,  # noqa: E402
                       open_apk, open_project)
from godot_files import GodotProject, Report  # noqa: E402

KT_DIR = "android_plugin/plugin/src/main/java/"
MANIFEST = "android_plugin/plugin/src/main/AndroidManifest.xml"
PERMISSIONS = ["CAMERA", "FOREGROUND_SERVICE", "FOREGROUND_SERVICE_MEDIA_PROJECTION", "RECORD_AUDIO"]
# MediaPipe's native library: in tasks-core since 0.10.33, in tasks-vision before.
MEDIAPIPE_LIBS = ("libmediapipe_tasks_jni.so", "libmediapipe_tasks_vision_jni.so")
KT_FUN = re.compile(r"(@UsedByGodot\s+)?(override\s+|private\s+|internal\s+)*fun\s+(\w+)\s*\(([^)]*)\)")
GD_CALL = re.compile(r'(\b_?\w*plugin)\.call\("(\w+)"')
GD_CONNECT = re.compile(r'\b_?\w*plugin\.connect\("(\w+)",\s*(\w+)')
ADMOB_ID = re.compile(rb"ca-app-pub-(\d{16})[~/]\d+")
GOOGLE_TEST_PUBLISHER = b"3940256099942544"
GODOT_METHODS = {"has_method", "has_signal", "connect", "is_connected"}


def split_args(text: str) -> list[str]:
    """Top-level comma split ("a, f(b, c)" -> 2 arguments)."""
    out, depth, start = [], 0, 0
    for i, c in enumerate(text):
        if c in "([{<":
            depth += 1
        elif c in ")]}>":
            depth -= 1
        elif c == "," and depth == 0:
            out.append(text[start:i])
            start = i + 1
    out.append(text[start:])
    return [a.strip() for a in out if a.strip()]


def balanced(text: str, start: int) -> str:
    """Text between the parenthesis that opens at or after start and its partner."""
    i = text.index("(", start)
    depth = 0
    for j in range(i, len(text)):
        depth += {"(": 1, ")": -1}.get(text[j], 0)
        if depth == 0:
            return text[i + 1:j]
    return text[i + 1:]


def line_of(text: str, pos: int) -> int:
    return text.count("\n", 0, pos) + 1


def strip_kt_comments(text: str) -> str:
    keep_lines = lambda m: "\n" * m.group(0).count("\n")
    return re.sub(r"//[^\n]*", "", re.sub(r"/\*.*?\*/", keep_lines, text, flags=re.S))


class CameraValidator:
    def __init__(self, project: GodotProject, report: Report):
        self.p = project
        self.r = report
        # project.files skips .gdignore folders, so look at the plugin directly.
        base = project.root / KT_DIR
        self.kotlin = {f.relative_to(project.root).as_posix(): strip_kt_comments(f.read_text(encoding="utf-8"))
                       for f in sorted(base.rglob("*.kt"))} if base.is_dir() else {}
        self.plugin_file = next((f for f, t in self.kotlin.items() if re.search(r":\s*GodotPlugin\(", t)), "")
        self.plugin = self.kotlin.get(self.plugin_file, "")
        self.methods: dict[str, tuple[int, bool]] = {}
        for m in KT_FUN.finditer(self.plugin):
            self.methods[m.group(3)] = (len(split_args(m.group(4))), bool(m.group(1)))

    def run(self, apk: Optional[Apk]) -> None:
        if not self.plugin:
            self.r.error("C001", KT_DIR, 0, "no Kotlin class that extends GodotPlugin")
            return
        self._methods()
        self._signals()
        self._packet()
        self._mirror()
        self._manifest()
        self._aar()
        self._image()
        if apk:
            self._apk(apk)

    def _scripts(self):
        for rel in self.p.files_with_ext(".gd"):
            if not rel.startswith(("tests/", "tools/", "addons/")):
                yield rel, self.p.read(rel)

    def _methods(self) -> None:
        used = set()
        for rel, text in self._scripts():
            for m in GD_CALL.finditer(text):
                name, line = m.group(2), line_of(text, m.start())
                if name in GODOT_METHODS:
                    continue
                used.add(name)
                if name not in self.methods:
                    self.r.error("C001", rel, line, f'plugin method "{name}" doesn\'t exist in {Path(self.plugin_file).name}')
                    continue
                want, exposed = self.methods[name]
                got = len(split_args(balanced(text, m.start()))) - 1
                if not exposed:
                    self.r.error("C001", rel, line, f'plugin method "{name}" isn\'t marked @UsedByGodot')
                elif got != want:
                    self.r.error("C001", rel, line, f'plugin method "{name}" takes {want} argument(s), the game passes {got}')
        if not used:
            self.r.error("C001", "", 0, "the game never calls the plugin")
        for name in sorted(n for n, (_, exposed) in self.methods.items() if exposed and n not in used):
            self.r.info("C001", self.plugin_file, 0, f'"{name}" is never used by the game')

    def _signals(self) -> None:
        signals = {}
        for m in re.finditer(r"val\s+(\w+)\s*=\s*SignalInfo\(", self.plugin):
            args = split_args(balanced(self.plugin, m.end() - 1))
            signals[args[0].strip('"')] = (len(args) - 1, m.group(1))
        registered = re.search(r"getPluginSignals\(\)[^=]*=\s*(?:set|mutableSet)Of\(([^)]*)\)", self.plugin)
        for name, (count, var) in signals.items():
            if not registered or var not in registered.group(1):
                self.r.error("C002", self.plugin_file, 0, f'signal "{name}" isn\'t returned by getPluginSignals()')
            for m in re.finditer(rf"emitSignal\({var}\.name", self.plugin):
                sent = len(split_args(balanced(self.plugin, m.start()))) - 1
                if sent != count:
                    self.r.error("C002", self.plugin_file, line_of(self.plugin, m.start()),
                                 f'signal "{name}" is declared with {count} value(s) but sent with {sent}')
        # A property declared after the init that uses it is null on Android.
        for rel, text in self._scripts():
            for m in GD_CONNECT.finditer(text):
                name, handler, line = m.group(1), m.group(2), line_of(text, m.start())
                if name not in signals:
                    self.r.error("C002", rel, line, f'the plugin has no signal "{name}"')
                    continue
                f = re.search(rf"^func\s+{handler}\(([^)]*)\)", text, re.M)
                if f and len(split_args(f.group(1))) != signals[name][0]:
                    self.r.error("C002", rel, line, f'{handler}() takes {len(split_args(f.group(1)))} value(s), '
                                                    f'signal "{name}" sends {signals[name][0]}')

    def _packet(self) -> None:
        def ints(text: str, pattern: str) -> Optional[list[int]]:
            m = re.search(pattern, text, re.S)
            return [int(x) for x in re.findall(r"\d+", m.group(1))] if m else None
        body = self.p.read("scripts/core/body.gd")
        game = ints(body, r"MEDIAPIPE_INDEX[^=]*=\s*\[([^\]]*)\]")
        header = ints(body, r"PACKET_HEADER\s*:?=\s*(\d+)")
        size = ints(body, r"PACKET_SIZE\s*:?=\s*(\d+)")
        if not game or not header or not size:
            self.r.error("C003", "scripts/core/body.gd", 0, "MEDIAPIPE_INDEX, PACKET_HEADER or PACKET_SIZE not found")
            return
        if size[0] != header[0] + 3 * len(game):
            self.r.error("C003", "scripts/core/body.gd", 0,
                         f"PACKET_SIZE is {size[0]} but {len(game)} joints need {header[0] + 3 * len(game)}")
        if ints(self.plugin, r"BODY_LANDMARKS\s*=\s*intArrayOf\(([^)]*)\)") != game:
            self.r.error("C003", self.plugin_file, 0, "BODY_LANDMARKS differs from the game's MEDIAPIPE_INDEX")
        if ints(self.plugin, r"PACKET_HEADER\s*=\s*(\d+)") != header:
            self.r.error("C003", self.plugin_file, 0, "PACKET_HEADER differs from the game's")
        joints = re.search(r"enum Joint\s*\{(.*?)\}", body, re.S)
        order = re.findall(r"\b([LR]_\w+)", joints.group(1)) if joints else []
        tool = self.p.read("tools/video_to_dance.py")
        names = re.search(r"^JOINTS\s*=\s*\[(.*?)\]", tool, re.S | re.M)
        if names and re.findall(r'"(\w+)"', names.group(1)) != order:
            self.r.error("C003", "tools/video_to_dance.py", 0, "JOINTS differs from the Joint list in body.gd")
        bridge = ints(self.p.read("tools/pose_bridge.py"), r"BODY_LANDMARKS\s*=\s*[\[(]([^\])]*)[\])]")
        if bridge is not None and bridge != game:
            self.r.error("C003", "tools/pose_bridge.py", 0, "BODY_LANDMARKS differs from the game's MEDIAPIPE_INDEX")

    def _mirror(self) -> None:
        flips = [(f, line_of(t, m.start())) for f, t in self.kotlin.items()
                 for m in re.finditer(r"\b1(?:\.0)?f?\s*-\s*[\w\[\]().]*\bx\(\)", t)]
        if len(flips) != 1:
            where = ", ".join(f"{Path(f).name}:{n}" for f, n in flips) or "nowhere"
            self.r.error("C004", self.plugin_file, 0,
                         f"x is mirrored {len(flips)} times in the plugin ({where}); it must be exactly once, or left and right swap")
        frame = self.p.read("scripts/core/pose_frame.gd")
        m = re.search(r"func from_packet\(.*?(?=\n(?:static )?func |\Z)", frame, re.S)
        if m and re.search(r"(?:1\.0|aspect)\s*-\s*\w*packet\[", m.group(0)):
            self.r.error("C004", "scripts/core/pose_frame.gd", 0, "from_packet() mirrors x again: the plugin already did")

    def _manifest(self) -> None:
        path = self.p.root / MANIFEST
        text = re.sub(r"<!--.*?-->", "", path.read_text(encoding="utf-8"), flags=re.S) if path.exists() else ""
        for perm in PERMISSIONS:
            if f'"android.permission.{perm}"' not in text:
                self.r.error("C005", MANIFEST, 0, f"permission {perm} missing")
        for f, t in self.kotlin.items():
            for m in re.finditer(r"class\s+(\w+)[^{]*:\s*(?:Lifecycle)?Service\(\)", t):
                if not re.search(rf'android:name="[\w.${{}}]*\.{m.group(1)}"', text):
                    self.r.error("C005", MANIFEST, 0, f"service {m.group(1)} ({Path(f).name}) isn't declared")
        if "org.godotengine.plugin.v2." not in text:
            self.r.error("C005", MANIFEST, 0, "plugin registration (org.godotengine.plugin.v2.…) missing: the game won't find it")

    def _aars(self) -> list[Path]:
        return sorted((self.p.root / "addons").glob("*/bin/*.aar"))

    def _aar(self) -> None:
        aars = self._aars()
        if not aars:
            self.r.error("C006", "addons/idol_pose/bin", 0, "no AAR: build it with: cd android_plugin && ./gradlew assemble")
        exposed = {n for n, (_, e) in self.methods.items() if e}
        for aar in aars:
            rel = aar.relative_to(self.p.root).as_posix()
            classes = aar_classes(aar)
            code = next((c for n, c in classes.items() if n.endswith("/" + Path(self.plugin_file).stem + ".class")), b"")
            old = sorted(n for n in exposed if n.encode() not in code)
            for f, t in self.kotlin.items():
                for m in re.finditer(r"^(?:\w+\s+)*class\s+(\w+)", t, re.M):
                    if not any(n.endswith("/" + m.group(1) + ".class") for n in classes):
                        old.append(m.group(1))
            if old:
                self.r.error("C006", rel, 0, f"older than the Kotlin code (missing: {', '.join(old)}); run ./gradlew assemble")
            import zipfile
            with zipfile.ZipFile(aar) as z:
                if self.p.exists("scripts/platform/ad_service.gd"):
                    self._admob(rel, b"".join(classes.values()) + z.read("AndroidManifest.xml"), "debug" in aar.name)
                if not any(n.startswith("assets/") and n.endswith(".task") for n in z.namelist()):
                    self.r.error("C007", rel, 0, "the pose model (.task) isn't inside: no body tracking on the phone")

    def _admob(self, rel: str, contents: bytes, test_build: bool) -> None:
        publishers = set(ADMOB_ID.findall(contents)) - {b"0" * 16}  # The ad library's own placeholder.
        if not publishers:
            self.r.error("C012", rel, 0, "no AdMob IDs: the Watch Ads button can't work")
        elif test_build and publishers != {GOOGLE_TEST_PUBLISHER}:
            self.r.error("C012", rel, 0, "a test build with real AdMob IDs: watching its ads can close the AdMob account")
        elif not test_build and GOOGLE_TEST_PUBLISHER in publishers:
            self.r.error("C012", rel, 0, "a release build with Google's test ad IDs: it would only show test ads")

    def _image(self) -> None:
        video = next((f for f in self.kotlin if f.endswith("VideoImporter.kt")), None)
        if video and ("rowStride" not in self.kotlin[video] or "pixelStride" not in self.kotlin[video]):
            self.r.warning("C008", video, 0, "ignores rowStride/pixelStride: pictures come out skewed on some phones")
        provider = self.p.read("scripts/providers/android_pose_provider.gd")
        if "image_from_rgba" in provider and not re.search(r"data\.size\(\)\s*!=", provider):
            self.r.warning("C008", "scripts/providers/android_pose_provider.gd", 0, "camera image size isn't checked before use")

    def _apk(self, apk: Apk) -> None:
        name = apk.path.name
        libs = sorted(n for n in apk.names if n.startswith("lib/") and n.endswith(".so"))
        abis = {n.split("/")[1] for n in libs}
        if "arm64-v8a" not in abis:
            self.r.error("C010", name, 0, "no arm64-v8a libraries: won't run on current phones")
        for abi in abis:
            if f"lib/{abi}/libgodot_android.so" not in apk.names:
                self.r.error("C010", name, 0, f"libgodot_android.so missing for {abi}")
            if not any(f"lib/{abi}/{lib}" in apk.names for lib in MEDIAPIPE_LIBS):
                self.r.error("C010", name, 0, f"MediaPipe's native library ({MEDIAPIPE_LIBS[0]}) missing for {abi}")
        for n in libs:
            if n.startswith("lib/arm64-v8a/") and 0 < elf_page_size(apk.read(n)) < 16384:
                self.r.warning("C011", name, 0, f"{Path(n).name} uses 4 KB memory pages: fine for testing, but Google Play "
                                                "rejects it (see the 16 KB note in docs/BUILD_FOR_ANDROID.md)")
        models = [n for n in apk.names if n.startswith("assets/") and n.endswith(".task")]
        if not models:
            self.r.error("C010", name, 0, "the pose model (.task) isn't in the APK: no body tracking")
        for n in models:
            if apk.info[n].file_size < 1_000_000:
                self.r.error("C010", name, 0, f"{n} is only {apk.info[n].file_size} bytes: broken download?")
        strings = manifest_strings(apk.read("AndroidManifest.xml")) if "AndroidManifest.xml" in apk.names else set()
        for perm in PERMISSIONS:
            if f"android.permission.{perm}" not in strings:
                self.r.error("C010", name, 0, f"permission {perm} missing from the APK")
        if not any(s.startswith("org.godotengine.plugin.v2.") for s in strings):
            self.r.error("C010", name, 0, "the plugin isn't registered in the APK: enable it in the export settings")
        dex = apk.dex()
        if self.p.exists("scripts/platform/ad_service.gd"):
            self._admob(name, dex + "\n".join(strings).encode(), "debuggable" in strings)
        for f, t in self.kotlin.items():
            package = re.search(r"^package\s+([\w.]+)", t, re.M)
            for m in re.finditer(r"^(?:\w+\s+)*class\s+(\w+)", t, re.M):
                descriptor = f"L{package.group(1).replace('.', '/')}/{m.group(1)};" if package else m.group(1)
                if descriptor.encode() not in dex:
                    self.r.error("C010", name, 0, f"class {m.group(1)} isn't in the APK (old build?)")
        for method in sorted(n for n, (_, e) in self.methods.items() if e):
            if method.encode() not in dex:
                self.r.error("C010", name, 0, f'plugin method "{method}" isn\'t in the APK (old build, or removed by minify)')
        self.r.info("C010", name, 0, f"{len(libs)} native libraries for {', '.join(sorted(abis))}; {len(models)} pose model(s)")


def main(argv: Optional[list[str]] = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    add_common_args(ap)
    ap.add_argument("--apk", help="also check an exported APK")
    args = ap.parse_args(argv)
    project, report = open_project(args.project), Report()
    CameraValidator(project, report).run(open_apk(args.apk, report, "C010"))
    return finish(report, "validate_camera", args)


if __name__ == "__main__":
    sys.exit(main())
