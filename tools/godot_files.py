"""Shared helpers for the Godot 4 project validators.

Used by tools/validate_project.py and tools/validate_scenes.py. Pure Python 3.9+, no
third-party packages. Understands:
  * Godot's text resource format (.tscn, .tres, project.godot, export_presets.cfg, .cfg)
  * enough GDScript to find extends/class_name/functions/signals/node paths/res:// paths
  * the engine class database (tools/godot_classes.json.gz, made by update_godot_classes.py)
"""
from __future__ import annotations

import fnmatch
import gzip
import json
import os
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Iterable, Optional

TOOLS_DIR = Path(__file__).resolve().parent
CLASS_DB_PATH = TOOLS_DIR / "godot_classes.json.gz"
RULES_PATH = TOOLS_DIR / "validation_rules.json"

# Directories never scanned (Godot's own cache, VCS, build outputs).
SKIP_DIRS = {".godot", ".git", ".import", ".gradle", "__pycache__", "node_modules", ".venv", "venv"}
TEXT_EXTENSIONS = {".gd", ".tscn", ".tres", ".cfg", ".godot", ".json", ".gdshader", ".import", ".uid", ".kts", ".kt", ".py"}


# --------------------------------------------------------------------------- report

@dataclass
class Issue:
    severity: str  # "error" | "warning" | "info"
    code: str
    file: str
    line: int
    message: str


class Report:
    """Collects issues; prints them grouped by file; computes the exit code."""

    def __init__(self) -> None:
        self.issues: list[Issue] = []

    def add(self, severity: str, code: str, file: str, line: int, message: str) -> None:
        self.issues.append(Issue(severity, code, file, int(line or 0), message))

    def error(self, code: str, file: str, line: int, message: str) -> None:
        self.add("error", code, file, line, message)

    def warning(self, code: str, file: str, line: int, message: str) -> None:
        self.add("warning", code, file, line, message)

    def info(self, code: str, file: str, line: int, message: str) -> None:
        self.add("info", code, file, line, message)

    def count(self, severity: str) -> int:
        return sum(1 for i in self.issues if i.severity == severity)

    def has_code(self, code: str) -> bool:
        return any(i.code == code for i in self.issues)

    def exit_code(self, strict: bool = False) -> int:
        if self.count("error"):
            return 1
        if strict and self.count("warning"):
            return 1
        return 0

    def to_json(self) -> str:
        return json.dumps({
            "errors": self.count("error"),
            "warnings": self.count("warning"),
            "issues": [i.__dict__ for i in self.issues],
        }, indent=2)

    def print(self, title: str, verbose: bool = False, stream=None) -> None:
        stream = stream or sys.stdout
        color = hasattr(stream, "isatty") and stream.isatty() and os.environ.get("NO_COLOR") is None
        paint = {"error": "\033[31m", "warning": "\033[33m", "info": "\033[36m"} if color else {}
        reset = "\033[0m" if color else ""
        shown = [i for i in self.issues if verbose or i.severity != "info"]
        shown.sort(key=lambda i: (i.file, i.line, i.code))
        current = None
        for issue in shown:
            if issue.file != current:
                current = issue.file
                print(f"\n{issue.file or '(project)'}", file=stream)
            where = f":{issue.line}" if issue.line else ""
            tag = f"{paint.get(issue.severity, '')}{issue.severity.upper():7}{reset}"
            print(f"  {tag} {issue.code} {where:6} {issue.message}", file=stream)
        errors, warnings = self.count("error"), self.count("warning")
        verdict = "OK" if errors == 0 else "FAILED"
        print(f"\n{title}: {verdict} - {errors} error(s), {warnings} warning(s)"
              + (f", {self.count('info')} note(s)" if verbose else ""), file=stream)


# --------------------------------------------------------------------------- text resources

@dataclass
class Section:
    tag: str
    attrs: dict[str, str]
    line: int
    props: dict[str, str] = field(default_factory=dict)
    prop_lines: dict[str, int] = field(default_factory=dict)


def _scan_balance(text: str, in_string: bool = False, depth: int = 0) -> tuple[bool, int]:
    """Track string/bracket state through text. Returns (in_string, depth)."""
    i = 0
    while i < len(text):
        ch = text[i]
        if in_string:
            if ch == "\\":
                i += 2
                continue
            if ch == '"':
                in_string = False
        else:
            if ch == '"':
                in_string = True
            elif ch in "([{":
                depth += 1
            elif ch in ")]}":
                depth -= 1
            elif ch == ";" and depth == 0:
                break  # comment in .cfg/.godot
        i += 1
    return in_string, depth


def unescape(s: str) -> str:
    out, i = [], 0
    while i < len(s):
        ch = s[i]
        if ch == "\\" and i + 1 < len(s):
            nxt = s[i + 1]
            mapping = {"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\", "'": "'"}
            if nxt in mapping:
                out.append(mapping[nxt])
                i += 2
                continue
            if nxt == "u" and i + 5 < len(s):
                try:
                    out.append(chr(int(s[i + 2:i + 6], 16)))
                    i += 6
                    continue
                except ValueError:
                    pass
        out.append(ch)
        i += 1
    return "".join(out)


def string_value(raw: str) -> Optional[str]:
    """'"abc"' -> 'abc'; anything that is not exactly one string literal -> None."""
    raw = raw.strip()
    if raw.startswith(("&\"", "^\"")):
        raw = raw[1:]
    if len(raw) >= 2 and raw[0] == '"' and raw[-1] == '"':
        in_str, _ = _scan_balance(raw[:-1])
        if in_str:
            return unescape(raw[1:-1])
    return None


def parse_header(text: str) -> tuple[str, dict[str, str]]:
    """'[node name="A" parent="." instance=ExtResource("1")]' -> ('node', {...})."""
    body = text.strip()[1:-1].strip()
    m = re.match(r"[\w.]+", body)
    tag = m.group(0) if m else ""
    rest = body[len(tag):]
    attrs: dict[str, str] = {}
    i = 0
    while i < len(rest):
        while i < len(rest) and rest[i].isspace():
            i += 1
        km = re.match(r"[\w/.:-]+", rest[i:])
        if not km:
            break
        key = km.group(0)
        i += len(key)
        if i >= len(rest) or rest[i] != "=":
            attrs[key] = ""
            continue
        i += 1
        start = i
        in_str, depth = False, 0
        while i < len(rest):
            ch = rest[i]
            if in_str:
                if ch == "\\":
                    i += 2
                    continue
                if ch == '"':
                    in_str = False
            elif ch == '"':
                in_str = True
            elif ch in "([{":
                depth += 1
            elif ch in ")]}":
                depth -= 1
            elif ch.isspace() and depth == 0:
                break
            i += 1
        raw = rest[start:i]
        sv = string_value(raw)
        attrs[key] = sv if sv is not None else raw
    return tag, attrs


def parse_resource_text(text: str) -> tuple[list[Section], list[tuple[int, str]]]:
    """Parse .tscn/.tres/.cfg/project.godot text into sections. Returns (sections, errors)."""
    lines = text.replace("\r\n", "\n").split("\n")
    sections: list[Section] = [Section("", {}, 1)]  # preamble (e.g. config_version=5)
    errors: list[tuple[int, str]] = []
    i = 0
    while i < len(lines):
        line = lines[i]
        stripped = line.strip()
        lineno = i + 1
        if not stripped or stripped.startswith(";") or stripped.startswith("#"):
            i += 1
            continue
        if stripped.startswith("["):
            header = stripped
            in_str, depth = _scan_balance(header)
            while (in_str or depth > 0) and i + 1 < len(lines):
                i += 1
                header += "\n" + lines[i]
                in_str, depth = _scan_balance(header)
            if not header.rstrip().endswith("]"):
                errors.append((lineno, "section header is not closed with ']'"))
            tag, attrs = parse_header(header)
            sections.append(Section(tag, attrs, lineno))
            i += 1
            continue
        eq = _top_level_eq(line)
        if eq < 0:
            errors.append((lineno, f"expected 'key = value', got: {stripped[:60]}"))
            i += 1
            continue
        key = line[:eq].strip()
        value = line[eq + 1:]
        in_str, depth = _scan_balance(value)
        while (in_str or depth > 0) and i + 1 < len(lines):
            i += 1
            value += "\n" + lines[i]
            in_str, depth = _scan_balance(value)
        if in_str or depth != 0:
            errors.append((lineno, f"value of '{key}' is not closed (missing quote or bracket)"))
        sk = string_value(key)
        key = sk if sk is not None else key
        sections[-1].props[key] = _strip_comment(value).strip()
        sections[-1].prop_lines[key] = lineno
        i += 1
    return sections, errors


def _strip_comment(value: str) -> str:
    """Drop a trailing '; comment' (outside strings and brackets), as Godot's parser does."""
    in_str, depth, i = False, 0, 0
    while i < len(value):
        ch = value[i]
        if in_str:
            if ch == "\\":
                i += 2
                continue
            if ch == '"':
                in_str = False
        elif ch == '"':
            in_str = True
        elif ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
        elif ch == ";" and depth == 0:
            return value[:i]
        i += 1
    return value


def _top_level_eq(line: str) -> int:
    in_str = False
    for idx, ch in enumerate(line):
        if ch == '"':
            in_str = not in_str
        elif ch == "=" and not in_str:
            return idx
    return -1


EXT_RE = re.compile(r'ExtResource\(\s*"([^"]*)"\s*\)')
SUB_RE = re.compile(r'SubResource\(\s*"([^"]*)"\s*\)')
GODOT3_REF_RE = re.compile(r"(?:Ext|Sub)Resource\(\s*\d+\s*\)")
STRING_RE = re.compile(r'"((?:[^"\\]|\\.)*)"')


def strings_in(raw: str) -> list[str]:
    return [unescape(m) for m in STRING_RE.findall(raw)]


def packed_strings(raw: str) -> list[str]:
    raw = raw.strip()
    if raw.startswith("PackedStringArray(") or raw.startswith("["):
        return strings_in(raw)
    sv = string_value(raw)
    return [sv] if sv is not None else []


def config_value(sections: list[Section], section: str, key: str) -> Optional[str]:
    for s in sections:
        if s.tag == section and key in s.props:
            return s.props[key]
    return None


def bool_value(raw: Optional[str]) -> Optional[bool]:
    if raw is None:
        return None
    raw = raw.strip()
    return True if raw == "true" else False if raw == "false" else None


def int_value(raw: Optional[str]) -> Optional[int]:
    if raw is None:
        return None
    sv = string_value(raw)
    try:
        return int(sv if sv is not None else raw)
    except ValueError:
        return None


# --------------------------------------------------------------------------- GDScript

@dataclass
class GDScriptInfo:
    path: str
    extends: Optional[str] = None
    extends_line: int = 0
    class_name: Optional[str] = None
    class_name_line: int = 0
    is_tool: bool = False
    functions: dict[str, int] = field(default_factory=dict)
    signals: dict[str, int] = field(default_factory=dict)
    variables: dict[str, int] = field(default_factory=dict)
    exports: set[str] = field(default_factory=set)
    constants: dict[str, tuple[int, str]] = field(default_factory=dict)
    inner_classes: set[str] = field(default_factory=set)
    enums: set[str] = field(default_factory=set)
    member_access: list[tuple[int, str, str]] = field(default_factory=list)  # (line, Name, member)
    node_refs: list[tuple[int, str, str]] = field(default_factory=list)   # (line, kind, path)
    res_paths: list[tuple[int, str, str]] = field(default_factory=list)   # (line, path, context)
    input_actions: list[tuple[int, str]] = field(default_factory=list)
    emitted_signals: list[tuple[int, str]] = field(default_factory=list)
    godot3: list[tuple[int, str]] = field(default_factory=list)
    indentation: list[tuple[int, str]] = field(default_factory=list)
    ignored_lines: set[int] = field(default_factory=set)


GODOT3_PATTERNS = [
    (re.compile(r"^\s*onready\s+var\b"), "Godot 3 syntax 'onready var': use '@onready var'"),
    (re.compile(r"^\s*export(\s*\(|\s+var\b)"), "Godot 3 syntax 'export': use '@export'"),
    (re.compile(r"^\s*tool\s*$"), "Godot 3 syntax 'tool': use '@tool'"),
    (re.compile(r"\byield\s*\("), "Godot 3 'yield()': use 'await'"),
    (re.compile(r"\.instance\(\s*\)"), "Godot 3 '.instance()': use '.instantiate()'"),
    (re.compile(r"\bsetget\b"), "Godot 3 'setget': use property set/get blocks"),
    (re.compile(r"\bconnect\(\s*\"\x00\d+\"\s*,\s*self\s*,"), "Godot 3 connect(signal, self, method): use signal.connect(callable)"),
    (re.compile(r"\b(KinematicBody2D|KinematicBody|Spatial|Position2D|Position3D|YSort)\b"), "Godot 3 class name (renamed in Godot 4)"),
    (re.compile(r"\bPool(String|Byte|Int|Real|Vector2|Vector3|Color)Array\b"), "Godot 3 Pool*Array: use Packed*Array"),
    (re.compile(r"\b(rand_range|stepify|deg2rad|rad2deg|str2var|var2str)\s*\("), "Godot 3 global function (renamed in Godot 4)"),
    (re.compile(r"\bOS\.get_ticks_m(sec|icros)\b"), "Godot 3 OS.get_ticks_*: use Time.get_ticks_*"),
    (re.compile(r"\.change_scene\s*\("), "Godot 3 change_scene(): use change_scene_to_file()"),
    (re.compile(r"\.empty\(\s*\)"), "Godot 3 .empty(): use .is_empty()"),
]

_PREV_OPERAND = re.compile(r"[\w\)\]\"\x00]$")
_KEYWORDS_BEFORE_EXPR = ("return", "and", "or", "not", "in", "await", "if", "elif", "while", "else")


def _tokenize_gdscript(text: str) -> tuple[list[str], dict[int, str], set[int]]:
    """Replace string literals with '"\\x00N"' placeholders and drop comments.

    Returns (code_lines, strings by placeholder index, line numbers that are entirely
    inside multi-line strings).
    """
    out: list[str] = []
    strings: dict[int, str] = {}
    string_lines: set[int] = set()
    i, n = 0, len(text)
    line_no = 1
    buf: list[str] = []
    while i < n:
        ch = text[i]
        if ch == "#":
            while i < n and text[i] != "\n":
                i += 1
            continue
        if ch in "\"'":
            prefix_raw = i > 0 and text[i - 1] == "r"
            triple = text.startswith(ch * 3, i)
            quote = ch * 3 if triple else ch
            j = i + len(quote)
            start_line = line_no
            val: list[str] = []
            while j < n and not text.startswith(quote, j):
                c = text[j]
                if c == "\\" and not prefix_raw and j + 1 < n:
                    val.append(text[j:j + 2])
                    j += 2
                    continue
                if c == "\n":
                    if not triple:
                        break
                    line_no += 1
                    string_lines.add(line_no)
                val.append(c)
                j += 1
            idx = len(strings)
            strings[idx] = unescape("".join(val)) if not prefix_raw else "".join(val)
            buf.append(f'"\x00{idx}"')
            # keep line structure: a multi-line string occupies its first line in code
            for _ in range(line_no - start_line):
                out.append("".join(buf))
                buf = []
            i = j + len(quote) if text.startswith(quote, j) else j  # unterminated: keep the newline
            continue
        if ch == "\n":
            out.append("".join(buf))
            buf = []
            line_no += 1
            i += 1
            continue
        buf.append(ch)
        i += 1
    out.append("".join(buf))
    return out, strings, string_lines


_NODE_REF_DOLLAR = re.compile(r"\$(\"\x00(\d+)\"|[A-Za-z_][\w/]*)")
_NODE_REF_PERCENT = re.compile(r"%([A-Za-z_]\w*)")
_GET_NODE = re.compile(r"(?<![\w.])(?:self\.)?get_node(?:_or_null)?\(\s*\"\x00(\d+)\"\s*\)")
_INPUT_ACTION = re.compile(
    r"\b(?:is_action(?:_just)?(?:_pressed|_released)?|is_action|get_action_(?:raw_)?strength|"
    r"action_press|action_release|get_axis|get_vector)\(([^)]*)\)")
_PLACEHOLDER = re.compile(r"\"\x00(\d+)\"")
_MEMBER_ACCESS = re.compile(r"(?<![\w.$%@])([A-Z]\w*)\.([A-Za-z_]\w*)")


def parse_gdscript(text: str, path: str = "") -> GDScriptInfo:
    info = GDScriptInfo(path=path)
    code_lines, strings, string_lines = _tokenize_gdscript(text)
    raw_lines = text.split("\n")
    depth = 0
    indent_char: Optional[str] = None
    for idx, code in enumerate(code_lines):
        lineno = idx + 1
        raw = raw_lines[idx] if idx < len(raw_lines) else ""
        if "validate:ignore" in raw:
            info.ignored_lines.add(lineno)
        stripped = code.strip()
        continuation = depth > 0 or (idx > 0 and code_lines[idx - 1].rstrip().endswith("\\"))
        if stripped and not continuation and lineno not in string_lines:
            lead = code[: len(code) - len(code.lstrip())]
            if lead:
                if " " in lead and "\t" in lead:
                    info.indentation.append((lineno, "mixes tabs and spaces in one indentation"))
                else:
                    ch = lead[0]
                    if indent_char is None:
                        indent_char = ch
                    elif ch != indent_char:
                        info.indentation.append((lineno, "uses %s for indentation but the file started with %s" % (
                            "spaces" if ch == " " else "tabs", "spaces" if indent_char == " " else "tabs")))
        _, d = _scan_balance(_PLACEHOLDER.sub("0", code))
        depth = max(0, depth + d)
        if not stripped:
            continue

        def sval(m: re.Match) -> str:
            return strings.get(int(m.group(1)), "")

        if re.match(r"@tool\b", stripped):
            info.is_tool = True
        m = re.match(r"^class_name\s+(\w+)(?:\s+extends\s+(.+))?$", stripped)
        if m and not code.startswith((" ", "\t")):
            info.class_name, info.class_name_line = m.group(1), lineno
            if m.group(2):
                info.extends, info.extends_line = _extends_target(m.group(2), strings), lineno
        m = re.match(r"^extends\s+(.+)$", stripped)
        if m and not code.startswith((" ", "\t")) and info.extends is None:
            info.extends, info.extends_line = _extends_target(m.group(1), strings), lineno
        top = not code.startswith((" ", "\t"))
        m = re.match(r"^(?:static\s+)?func\s+(\w+)", stripped)
        if m and top:
            info.functions.setdefault(m.group(1), lineno)
        m = re.match(r"^signal\s+(\w+)", stripped)
        if m and top:
            info.signals.setdefault(m.group(1), lineno)
        m = re.match(r"^class\s+(\w+)", stripped)
        if m and top:
            info.inner_classes.add(m.group(1))
        m = re.match(r"^enum\s*(\w*)\s*\{?", stripped)
        if m and top:
            if m.group(1):
                info.enums.add(m.group(1))
            else:  # unnamed enum: its values become script constants
                body, j = stripped, idx + 1
                while "}" not in body and j < len(code_lines):
                    body += " " + code_lines[j]
                    j += 1
                for value in re.findall(r"([A-Za-z_]\w*)\s*(?:=[^,}]*)?[,}]", body.split("{", 1)[-1]):
                    info.constants.setdefault(value, (lineno, ""))
        m = re.match(r"^(?:@[\w(),\s\"\x00]*\s+)*(?:static\s+)?var\s+(\w+)", stripped)
        if m and top:
            info.variables.setdefault(m.group(1), lineno)
            if "@export" in stripped:
                info.exports.add(m.group(1))
        m = re.match(r"^const\s+(\w+)\s*(?::[^=]*)?=\s*(.*)$", stripped)
        if m and top:
            value = m.group(2)
            j = idx + 1
            _, dd = _scan_balance(_PLACEHOLDER.sub("0", value))
            while dd > 0 and j < len(code_lines):
                value += "\n" + code_lines[j]
                _, dd = _scan_balance(_PLACEHOLDER.sub("0", value))
                j += 1
            info.constants[m.group(1)] = (lineno, value)

        for pattern, message in GODOT3_PATTERNS:
            if pattern.search(code):
                info.godot3.append((lineno, message))

        for m in _NODE_REF_DOLLAR.finditer(code):
            p = strings.get(int(m.group(2)), "") if m.group(2) else m.group(1)
            info.node_refs.append((lineno, "$", p))
        for m in _NODE_REF_PERCENT.finditer(code):
            before = code[: m.start()].rstrip()
            if before.endswith("$"):
                continue
            last_word = re.search(r"(\w+)$", before)
            if before and _PREV_OPERAND.search(before) and not (last_word and last_word.group(1) in _KEYWORDS_BEFORE_EXPR):
                continue  # modulo operator
            info.node_refs.append((lineno, "%", m.group(1)))
        for m in _GET_NODE.finditer(code):
            info.node_refs.append((lineno, "get_node", sval(m)))

        for m in _PLACEHOLDER.finditer(code):
            value = strings.get(int(m.group(1)), "")
            if value.startswith("res://"):
                before = code[: m.start()]
                ctx = "preload" if re.search(r"preload\(\s*$", before) else "load" if re.search(r"\bload\(\s*$", before) else "string"
                info.res_paths.append((lineno, value, ctx))
        for m in _INPUT_ACTION.finditer(code):
            for pm in _PLACEHOLDER.finditer(m.group(1)):
                info.input_actions.append((lineno, strings.get(int(pm.group(1)), "")))
        for m in _MEMBER_ACCESS.finditer(code):
            info.member_access.append((lineno, m.group(1), m.group(2)))
        for m in re.finditer(r"\bemit_signal\(\s*\"\x00(\d+)\"", code):
            info.emitted_signals.append((lineno, sval(m)))
    return info


def _extends_target(raw: str, strings: dict[int, str]) -> str:
    raw = raw.strip().rstrip(":")
    m = _PLACEHOLDER.match(raw)
    if m:
        return strings.get(int(m.group(1)), "")
    return raw.split()[0] if raw else raw


def parse_int_list(raw: str) -> Optional[list[int]]:
    """Find the first [..] or (..) or {..} list of integers in a constant's source text."""
    m = re.search(r"[\[\(\{]([\d\s,]+)[\]\)\}]", raw)
    if not m:
        return None
    return [int(x) for x in re.findall(r"\d+", m.group(1))]


# --------------------------------------------------------------------------- class DB

class ClassDB:
    """Engine classes (names, parents, properties, signals, methods) from the API dump."""

    def __init__(self, data: dict):
        self.version: str = data.get("godot_version", "?")
        self.classes: dict[str, dict] = data.get("classes", {})
        self.singletons: set[str] = set(data.get("singletons", []))
        self.builtin_types: set[str] = set(data.get("builtin_types", []))
        self._cache: dict[tuple[str, str], frozenset] = {}

    @classmethod
    def load(cls, path: Path = CLASS_DB_PATH) -> Optional["ClassDB"]:
        if not path.exists():
            return None
        with gzip.open(path, "rt", encoding="utf-8") as f:
            return cls(json.load(f))

    def has(self, name: str) -> bool:
        return name in self.classes

    def parent(self, name: str) -> str:
        return self.classes.get(name, {}).get("p", "")

    def instantiable(self, name: str) -> bool:
        return bool(self.classes.get(name, {}).get("i", False))

    def is_a(self, name: str, base: str) -> bool:
        seen = 0
        while name and seen < 64:
            if name == base:
                return True
            name = self.parent(name)
            seen += 1
        return False

    def _collect(self, name: str, key: str) -> frozenset:
        ck = (name, key)
        if ck not in self._cache:
            out: set[str] = set()
            n = name
            while n:
                out.update(self.classes.get(n, {}).get(key, []))
                n = self.parent(n)
            self._cache[ck] = frozenset(out)
        return self._cache[ck]

    def properties(self, name: str) -> frozenset:
        return self._collect(name, "props")

    def signals(self, name: str) -> frozenset:
        return self._collect(name, "sig")

    def methods(self, name: str) -> frozenset:
        return self._collect(name, "m")

    def constants(self, name: str) -> frozenset:
        """Constants, enum names and enum values (e.g. NOTIFICATION_READY, PROCESS_MODE_ALWAYS)."""
        return self._collect(name, "c")

    def members(self, name: str) -> frozenset:
        return self.methods(name) | self.properties(name) | self.signals(name) | self.constants(name)


# --------------------------------------------------------------------------- project

class GodotProject:
    """File index + caches for one Godot project directory."""

    def __init__(self, root: Path, rules: Optional[dict] = None, class_db: Optional[ClassDB] = None):
        self.root = root.resolve()
        self.rules = rules if rules is not None else load_rules(self.root)
        self.class_db = class_db if class_db is not None else ClassDB.load()
        ignore = [p.strip("/") for p in self.rules.get("ignore_paths", [])]
        self.files: list[str] = []          # project-relative POSIX paths
        for dirpath, dirnames, filenames in os.walk(self.root):
            rel_dir = Path(dirpath).relative_to(self.root).as_posix()
            rel_dir = "" if rel_dir == "." else rel_dir
            if ".gdignore" in filenames and rel_dir:
                dirnames[:] = []
                continue
            dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS
                                 and not any(fnmatch.fnmatch(f"{rel_dir}/{d}".lstrip("/"), pat) for pat in ignore))
            for fn in sorted(filenames):
                self.files.append(f"{rel_dir}/{fn}".lstrip("/"))
        self.file_set = set(self.files)
        self._lower = {f.lower(): f for f in self.files}
        self._text: dict[str, str] = {}
        self._scripts: dict[str, GDScriptInfo] = {}
        self._class_index: Optional[dict[str, str]] = None

    # paths
    @staticmethod
    def res_to_rel(res_path: str) -> str:
        return res_path[len("res://"):] if res_path.startswith("res://") else res_path

    def exists(self, rel: str) -> bool:
        rel = rel.rstrip("/")
        return rel in self.file_set or (self.root / rel).is_dir()

    def case_mismatch(self, rel: str) -> Optional[str]:
        """Real path if rel only exists with different letter case (breaks on Android/Linux)."""
        if rel in self.file_set:
            return None
        return self._lower.get(rel.lower())

    def files_with_ext(self, *exts: str) -> list[str]:
        return [f for f in self.files if f.endswith(exts)]

    def read(self, rel: str) -> str:
        if rel not in self._text:
            try:
                self._text[rel] = (self.root / rel).read_text(encoding="utf-8")
            except (OSError, UnicodeDecodeError):
                self._text[rel] = ""
        return self._text[rel]

    # scripts
    def script(self, rel: str) -> Optional[GDScriptInfo]:
        if rel not in self._scripts:
            if rel not in self.file_set:
                return None
            self._scripts[rel] = parse_gdscript(self.read(rel), rel)
        return self._scripts[rel]

    def class_index(self) -> dict[str, str]:
        """class_name -> script path (first one wins; duplicates reported by validate_project)."""
        if self._class_index is None:
            self._class_index = {}
            for rel in self.files_with_ext(".gd"):
                info = self.script(rel)
                if info and info.class_name and info.class_name not in self._class_index:
                    self._class_index[info.class_name] = rel
        return self._class_index

    def script_chain(self, rel: str) -> tuple[list[GDScriptInfo], Optional[str]]:
        """Script inheritance chain (most derived first) and the native base class name.

        Native base is None when it can't be resolved (unknown class or inner class)."""
        chain: list[GDScriptInfo] = []
        seen: set[str] = set()
        current: Optional[str] = rel
        while current and current not in seen:
            seen.add(current)
            info = self.script(current)
            if info is None:
                return chain, None
            chain.append(info)
            ext = info.extends
            if not ext:
                return chain, "RefCounted"
            if ext.startswith("res://"):
                current = self.res_to_rel(ext)
                continue
            if "." in ext:
                return chain, None
            if ext in self.class_index():
                current = self.class_index()[ext]
                continue
            if self.class_db is None or self.class_db.has(ext):
                return chain, ext
            return chain, None
        return chain, None

    def script_functions(self, rel: str) -> set[str]:
        chain, base = self.script_chain(rel)
        out: set[str] = set()
        for info in chain:
            out.update(info.functions)
        if base and self.class_db:
            out.update(self.class_db.methods(base))
        return out

    def script_signals(self, rel: str) -> set[str]:
        chain, base = self.script_chain(rel)
        out: set[str] = set()
        for info in chain:
            out.update(info.signals)
        if base and self.class_db:
            out.update(self.class_db.signals(base))
        return out

    def script_members(self, rel: str) -> set[str]:
        chain, _ = self.script_chain(rel)
        out: set[str] = set()
        for info in chain:
            out.update(info.variables)
        return out


def load_rules(root: Path) -> dict:
    """Project rules: <project>/tools/validation_rules.json if present (else empty)."""
    for candidate in (root / "tools" / "validation_rules.json",):
        if candidate.exists():
            try:
                return json.loads(candidate.read_text(encoding="utf-8"))
            except json.JSONDecodeError:
                return {"_invalid": str(candidate)}
    return {}


def find_project_root(start: Path) -> Optional[Path]:
    p = start.resolve()
    for candidate in [p, *p.parents]:
        if (candidate / "project.godot").exists():
            return candidate
    return None


def iter_lines_with(text: str, needle: str) -> Iterable[tuple[int, str]]:
    for i, line in enumerate(text.split("\n"), 1):
        if needle in line:
            yield i, line
