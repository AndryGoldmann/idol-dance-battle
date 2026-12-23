#!/usr/bin/env python3
"""Validate every scene (.tscn) and text resource (.tres) of a Godot 4 project.

Catches the mistakes that otherwise only show up when a scene is opened or played:

  S001  header: not a Godot 4 file (format=3), unknown tag, parse errors
  S002  ext_resource: missing id/type/path, duplicate id, file not found, wrong letter case,
        stale uid
  S003  sub_resource: missing/duplicate id, unknown resource type
  S004  ExtResource()/SubResource() pointing to an undefined id (or used before definition)
  S005  unused ext_resource / sub_resource                                       (warning)
  S006  node tree: no root / several roots, parent path not found, duplicate sibling names,
        invalid characters in names, node without type or instance
  S007  unknown or abstract node class
  S008  attached script missing, not a Script, or extends a class the node isn't
        (e.g. a script that extends Control on a Node2D)
  S009  signal connection: node not found, signal doesn't exist, method doesn't exist
  S010  node paths used in the attached script ($Path, %Unique, get_node("...")) that do
        not exist in the scene
  S011  duplicate unique names (%Name) in one scene
  S012  scene instancing cycle
  S013  property that the node/resource class doesn't have (typo?)              (warning)
  S014  duplicate node unique_id
  S015  load_steps doesn't match the resource count                             (warning)
  S016  _on_* handler in a scene's script that nothing connects: no [connection] in
        any scene and no .connect()/Callable in code, so the button does nothing (warning)

Usage:
    python3 tools/validate_scenes.py [PROJECT_DIR] [--files scenes/a.tscn ...]
                                     [--json] [--strict] [--verbose]
Add "# validate:ignore" at the end of a script line to skip its node-path check (for nodes
that are created at runtime).

Exit code: 0 = no errors (warnings allowed unless --strict), 1 = errors found.
"""
from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Optional

sys.path.insert(0, str(Path(__file__).resolve().parent))
from godot_files import (EXT_RE, GODOT3_REF_RE, SUB_RE, GodotProject, Report, Section,  # noqa: E402
                         find_project_root, int_value, parse_resource_text)

NAME_INVALID = re.compile(r'[.:@/"%]')
SKIP_NODE_PROPS = {"script", "unique_name_in_owner", "editable"}


@dataclass
class Node:
    name: str
    type: Optional[str]
    path: str
    line: int
    scene: str                       # scene file that defines this node
    props: dict[str, str] = field(default_factory=dict)
    prop_lines: dict[str, int] = field(default_factory=dict)
    script: Optional[str] = None     # project-relative path of the attached script
    unique: bool = False
    instance: Optional[str] = None   # project-relative path of the instanced scene
    parent: Optional["Node"] = None
    children: dict[str, "Node"] = field(default_factory=dict)
    from_instance: bool = False


@dataclass
class ParsedScene:
    rel: str
    sections: list[Section]
    tag: str
    header: dict[str, str]
    ext: dict[str, Section]
    sub: dict[str, Section]
    root: Optional[Node] = None
    nodes: dict[str, Node] = field(default_factory=dict)  # this file's own nodes by path


class SceneValidator:
    def __init__(self, project: GodotProject, report: Report):
        self.p = project
        self.r = report
        self.db = project.class_db
        self._parsed: dict[str, Optional[ParsedScene]] = {}
        self._expanded: dict[str, Optional[Node]] = {}
        self._uid_map: Optional[dict[str, str]] = None

    # ------------------------------------------------------------------ entry points
    def validate_all(self, files: Optional[list[str]] = None) -> None:
        targets = files or self.p.files_with_ext(".tscn", ".tres")
        for rel in targets:
            self.validate_file(rel)
        self._check_unconnected_handlers(targets)

    def _check_unconnected_handlers(self, targets: list[str]) -> None:
        """Handlers named _on_* that nothing ever connects (typically a forgotten [connection])."""
        connected: set[str] = set()
        scripts: set[str] = set()
        for rel in self.p.files_with_ext(".tscn"):
            ps = self.parse(rel)
            if ps is None:
                continue
            connected.update(s.attrs.get("method", "") for s in ps.sections if s.tag == "connection")
            if rel in targets:
                scripts.update(n.script for n in ps.nodes.values() if n.script and n.script.endswith(".gd"))
        code_by_script = {rel: self.p.read(rel) for rel in self.p.files_with_ext(".gd")}
        for script in sorted(scripts):
            info = self.p.script(script)
            if info is None:
                continue
            for name, line in info.functions.items():
                if not name.startswith("_on_") or name in connected or line in info.ignored_lines:
                    continue
                pattern = re.compile(rf"\b{re.escape(name)}\b")
                uses = sum(len(pattern.findall(code)) for code in code_by_script.values())
                if uses > 1:  # referenced somewhere besides its own definition
                    continue
                self.r.warning("S016", script, line, f"{name}() is never connected (no [connection] in any scene, "
                               "no .connect() in code): whatever should trigger it does nothing")

    def validate_file(self, rel: str) -> None:
        if rel not in self.p.file_set:
            self.r.error("S001", rel, 0, "file not found")
            return
        ps = self.parse(rel, report=True)
        if ps is None:
            return
        self._check_resources(ps)
        if ps.tag == "gd_scene":
            self._check_nodes(ps)
            root = self.expanded(rel, [])
            if root is not None:
                self._check_scripts(ps)
                self._check_connections(ps, root)
                self._check_node_refs(ps)
                self._check_properties(ps)

    # ------------------------------------------------------------------ parsing
    def parse(self, rel: str, report: bool = False) -> Optional[ParsedScene]:
        if rel in self._parsed and not report:
            return self._parsed[rel]
        text = self.p.read(rel)
        sections, errors = parse_resource_text(text)
        if report:
            for line, msg in errors:
                self.r.error("S001", rel, line, msg)
        body = [s for s in sections if s.tag]
        if not body or body[0].tag not in ("gd_scene", "gd_resource"):
            if report:
                self.r.error("S001", rel, 1, "first section must be [gd_scene ...] or [gd_resource ...]")
            self._parsed[rel] = None
            return None
        head = body[0]
        fmt = int_value(head.attrs.get("format"))
        if report:
            if fmt is None:
                self.r.error("S001", rel, head.line, "header has no format=... attribute")
            elif fmt < 3:
                self.r.error("S001", rel, head.line, f"format={fmt} is a Godot 3 file; Godot 4 needs format=3 "
                             "(open and re-save it in Godot 4, or run the project converter)")
            elif fmt > 4:
                self.r.warning("S001", rel, head.line, f"format={fmt} is newer than this validator knows")
            if GODOT3_REF_RE.search(text):
                self.r.error("S001", rel, 0, "uses Godot 3 numeric ExtResource(1)/SubResource(1) ids")
            known = {"gd_scene", "gd_resource", "ext_resource", "sub_resource", "node", "connection",
                     "editable", "resource"}
            for s in body:
                if s.tag not in known:
                    self.r.error("S001", rel, s.line, f"unknown section [{s.tag}]")
        ps = ParsedScene(rel, sections, head.tag, head.attrs, {}, {})
        for s in body:
            if s.tag == "ext_resource" and "id" in s.attrs:
                ps.ext.setdefault(s.attrs["id"], s)
            elif s.tag == "sub_resource" and "id" in s.attrs:
                ps.sub.setdefault(s.attrs["id"], s)
        self._parsed[rel] = ps
        return ps

    def ext_path(self, ps: ParsedScene, ref_id: str) -> Optional[str]:
        s = ps.ext.get(ref_id)
        if s is None:
            return None
        path = s.attrs.get("path", "")
        if not path and s.attrs.get("uid"):
            path = self.uid_map().get(s.attrs["uid"], "")
        return self.p.res_to_rel(path) if path else None

    def uid_map(self) -> dict[str, str]:
        if self._uid_map is None:
            self._uid_map = {}
            for rel in self.p.files:
                if rel.endswith(".uid"):
                    uid = self.p.read(rel).strip()
                    self._uid_map.setdefault(uid, "res://" + rel[:-4])
                elif rel.endswith((".tscn", ".tres")):
                    m = re.search(r'^\[gd_(?:scene|resource)[^\]]*uid="(uid://[^"]+)"', self.p.read(rel), re.M)
                    if m:
                        self._uid_map.setdefault(m.group(1), "res://" + rel)
                elif rel.endswith(".import"):
                    m = re.search(r'^uid="(uid://[^"]+)"', self.p.read(rel), re.M)
                    if m:
                        self._uid_map.setdefault(m.group(1), "res://" + rel[:-7])
        return self._uid_map

    # ------------------------------------------------------------------ resources
    def _check_resources(self, ps: ParsedScene) -> None:
        rel = ps.rel
        body = [s for s in ps.sections if s.tag]
        seen_ext: dict[str, int] = {}
        seen_sub: dict[str, int] = {}
        defined_sub_order: list[str] = []
        used_ext: set[str] = set()
        used_sub: set[str] = set()
        for s in body:
            if s.tag == "ext_resource":
                rid, typ, path = s.attrs.get("id"), s.attrs.get("type"), s.attrs.get("path")
                if not rid:
                    self.r.error("S002", rel, s.line, "ext_resource without id")
                    continue
                if rid in seen_ext:
                    self.r.error("S002", rel, s.line, f'duplicate ext_resource id "{rid}" (first on line {seen_ext[rid]})')
                seen_ext[rid] = s.line
                if not typ:
                    self.r.error("S002", rel, s.line, f'ext_resource "{rid}" has no type')
                uid = s.attrs.get("uid", "")
                if not path and not uid:
                    self.r.error("S002", rel, s.line, f'ext_resource "{rid}" has no path')
                    continue
                if path:
                    if not path.startswith("res://"):
                        self.r.error("S002", rel, s.line, f'ext_resource path "{path}" must start with res://')
                        continue
                    target = self.p.res_to_rel(path)
                    if not self.p.exists(target):
                        real = self.p.case_mismatch(target)
                        if real:
                            self.r.error("S002", rel, s.line, f'"{path}" has the wrong letter case (file is res://{real});'
                                         " works on Windows but fails on Android/Linux")
                        else:
                            self.r.error("S002", rel, s.line, f'ext_resource "{rid}" points to missing file {path}')
                    if uid and uid in self.uid_map() and self.uid_map()[uid] != path:
                        self.r.warning("S002", rel, s.line, f"stale uid {uid}: it belongs to {self.uid_map()[uid]}, "
                                       f"Godot will fall back to {path}")
                elif uid not in self.uid_map():
                    self.r.error("S002", rel, s.line, f'ext_resource "{rid}" has only an unknown uid {uid}')
                if typ == "Script" and path and not path.endswith((".gd", ".cs", ".gdshader")):
                    self.r.warning("S002", rel, s.line, f'Script resource "{path}" is not a .gd file')
                if typ == "PackedScene" and path and not path.endswith((".tscn", ".scn")):
                    self.r.error("S002", rel, s.line, f'PackedScene resource "{path}" is not a scene file')
            elif s.tag == "sub_resource":
                rid, typ = s.attrs.get("id"), s.attrs.get("type")
                if not rid:
                    self.r.error("S003", rel, s.line, "sub_resource without id")
                    continue
                if rid in seen_sub:
                    self.r.error("S003", rel, s.line, f'duplicate sub_resource id "{rid}" (first on line {seen_sub[rid]})')
                seen_sub[rid] = s.line
                if not typ:
                    self.r.error("S003", rel, s.line, f'sub_resource "{rid}" has no type')
                elif self.db and not self.db.has(typ) and not self.p.class_index().get(typ):
                    self.r.error("S003", rel, s.line, f'unknown resource type "{typ}"')
                defined_sub_order.append(rid)
            # references inside this section
            if s.tag in ("sub_resource", "node", "resource"):
                for key, raw in list(s.props.items()) + [(k, v) for k, v in s.attrs.items()]:
                    line = s.prop_lines.get(key, s.line)
                    for ref in EXT_RE.findall(raw):
                        used_ext.add(ref)
                        if ref not in seen_ext:
                            self.r.error("S004", rel, line, f'ExtResource("{ref}") is not defined')
                    for ref in SUB_RE.findall(raw):
                        used_sub.add(ref)
                        if ref not in seen_sub:
                            msg = "is used before it is defined" if ref in ps.sub else "is not defined"
                            self.r.error("S004", rel, line, f'SubResource("{ref}") {msg}')
        for rid, line in seen_ext.items():
            if rid not in used_ext:
                self.r.warning("S005", rel, line, f'ext_resource "{rid}" is never used')
        for rid, line in seen_sub.items():
            if rid not in used_sub:
                self.r.warning("S005", rel, line, f'sub_resource "{rid}" is never used')
        steps = int_value(ps.header.get("load_steps"))
        if steps is not None and steps != len(seen_ext) + len(seen_sub) + 1:
            self.r.warning("S015", rel, body[0].line, f"load_steps={steps} but the file has "
                           f"{len(seen_ext) + len(seen_sub) + 1} steps (Godot fixes this when re-saving)")
        if ps.tag == "gd_resource":
            typ = ps.header.get("type", "")
            if not typ:
                self.r.error("S001", rel, body[0].line, "gd_resource has no type")
            elif self.db and not self.db.has(typ) and typ not in self.p.class_index():
                self.r.error("S003", rel, body[0].line, f'unknown resource type "{typ}"')
            if any(s.tag == "node" for s in body):
                self.r.error("S001", rel, 0, "a .tres resource can't contain [node] sections")

    # ------------------------------------------------------------------ node tree
    def _build_own_tree(self, ps: ParsedScene, report: bool) -> None:
        rel = ps.rel
        ps.nodes.clear()
        ps.root = None
        unique_ids: dict[str, int] = {}
        for s in ps.sections:
            if s.tag != "node":
                continue
            name = s.attrs.get("name", "")
            parent = s.attrs.get("parent")
            typ = s.attrs.get("type")
            inst = s.attrs.get("instance")
            if report:
                if not name:
                    self.r.error("S006", rel, s.line, "node without a name")
                elif NAME_INVALID.search(name):
                    self.r.error("S006", rel, s.line, f'node name "{name}" contains an invalid character (. : @ / " %)')
                uid = s.attrs.get("unique_id")
                if uid:
                    if uid in unique_ids:
                        self.r.error("S014", rel, s.line, f"duplicate unique_id={uid} (also line {unique_ids[uid]})")
                    unique_ids[uid] = s.line
            inst_rel = None
            if inst:
                m = EXT_RE.search(inst)
                if m:
                    ext = ps.ext.get(m.group(1))
                    if ext is not None and ext.attrs.get("type") != "PackedScene" and report:
                        self.r.error("S006", rel, s.line, f'node "{name}" instances a {ext.attrs.get("type")}, not a PackedScene')
                    inst_rel = self.ext_path(ps, m.group(1))
            node = Node(name=name, type=typ, path="", line=s.line, scene=rel, props=dict(s.props),
                        prop_lines=dict(s.prop_lines), instance=inst_rel,
                        unique=s.props.get("unique_name_in_owner", "").strip() == "true")
            sm = EXT_RE.search(s.props.get("script", ""))
            if sm:
                ext = ps.ext.get(sm.group(1))
                if ext is not None and ext.attrs.get("type") not in ("Script", "GDScript", "CSharpScript") and report:
                    self.r.error("S008", rel, s.prop_lines.get("script", s.line), f'script of "{name}" is a {ext.attrs.get("type")}, not a Script')
                node.script = self.ext_path(ps, sm.group(1))
            if parent is None:
                if ps.root is not None:
                    if report:
                        self.r.error("S006", rel, s.line, f'second root node "{name}" (only one node may have no parent)')
                    continue
                if ps.nodes and report:
                    self.r.error("S006", rel, s.line, "the root node must be the first node")
                node.path = "."
                ps.root = node
                ps.nodes["."] = node
                continue
            if ps.root is None:
                if report:
                    self.r.error("S006", rel, s.line, f'node "{name}" appears before the root node')
                continue
            parent_node = ps.nodes.get(parent)
            if parent_node is None:
                # Might be a child of a node inside an instanced scene (editable children).
                if not self._parent_inside_instance(ps, parent):
                    if report:
                        self.r.error("S006", rel, s.line, f'parent "{parent}" of node "{name}" not found')
                    continue
                node.path = f"{parent}/{name}" if parent != "." else name
                ps.nodes[node.path] = node
                continue
            if name in parent_node.children:
                if report:
                    self.r.error("S006", rel, s.line, f'duplicate node name "{name}" under "{parent}"')
                continue
            node.path = name if parent == "." else f"{parent}/{name}"
            node.parent = parent_node
            parent_node.children[name] = node
            ps.nodes[node.path] = node
            if not typ and not inst_rel and report and not self._inside_instance(parent_node):
                self.r.error("S006", rel, s.line, f'node "{name}" has neither a type nor an instance')

    def _parent_inside_instance(self, ps: ParsedScene, parent: str) -> bool:
        parts = parent.split("/")
        for i in range(len(parts), 0, -1):
            candidate = "/".join(parts[:i])
            node = ps.nodes.get(candidate)
            if node is not None:
                return node.instance is not None or self._inside_instance(node)
        return False

    @staticmethod
    def _inside_instance(node: Optional[Node]) -> bool:
        while node is not None:
            if node.instance:
                return True
            node = node.parent
        return False

    def _check_nodes(self, ps: ParsedScene) -> None:
        self._build_own_tree(ps, report=True)
        rel = ps.rel
        if ps.root is None:
            self.r.error("S006", rel, 0, "scene has no root node")
            return
        uniques: dict[str, int] = {}
        for node in ps.nodes.values():
            if node.type and self.db:
                if not self.db.has(node.type):
                    if node.type not in self.p.class_index():
                        self.r.error("S007", rel, node.line, f'unknown node type "{node.type}"')
                elif not self.db.instantiable(node.type):
                    self.r.error("S007", rel, node.line, f'"{node.type}" is abstract and can\'t be a node')
                elif not self.db.is_a(node.type, "Node"):
                    self.r.error("S007", rel, node.line, f'"{node.type}" is not a Node class')
            if node.unique:
                if node.name in uniques:
                    self.r.error("S011", rel, node.line, f'unique name %{node.name} is used twice (also line {uniques[node.name]})')
                uniques[node.name] = node.line

    # ------------------------------------------------------------------ expanded tree (with instances)
    def expanded(self, rel: str, stack: list[str]) -> Optional[Node]:
        if rel in stack:
            self.r.error("S012", stack[-1] if stack else rel, 0, "scene instancing cycle: " + " -> ".join(stack + [rel]))
            return None
        if rel in self._expanded:
            return self._expanded[rel]
        ps = self.parse(rel)
        if ps is None or ps.tag != "gd_scene":
            self._expanded[rel] = None
            return None
        self._build_own_tree(ps, report=False)
        if ps.root is None:
            self._expanded[rel] = None
            return None
        stack = stack + [rel]
        for node in list(ps.nodes.values()):
            if node.instance and node.instance in self.p.file_set:
                sub_root = self.expanded(node.instance, stack)
                if sub_root is not None:
                    if node.type is None:
                        node.type = sub_root.type
                    if node.script is None:
                        node.script = sub_root.script
                    for child in sub_root.children.values():
                        if child.name not in node.children:
                            node.children[child.name] = self._clone(child, node)
        # Editable-children overrides and nodes added under instanced nodes.
        for path, node in list(ps.nodes.items()):
            if node.parent is None and path != ".":
                parent_path = path.rsplit("/", 1)[0] if "/" in path else "."
                parent = self.resolve(ps.root, parent_path)
                if parent is not None:
                    existing = parent.children.get(node.name)
                    if existing is not None:
                        existing.props.update(node.props)
                        if node.script:
                            existing.script = node.script
                    else:
                        node.parent = parent
                        parent.children[node.name] = node
        self._expanded[rel] = ps.root
        return ps.root

    def _clone(self, node: Node, parent: Node) -> Node:
        copy = Node(name=node.name, type=node.type, path=node.path, line=node.line, scene=node.scene,
                    props=dict(node.props), prop_lines=dict(node.prop_lines), script=node.script,
                    unique=node.unique, instance=node.instance, parent=parent, from_instance=True)
        for child in node.children.values():
            copy.children[child.name] = self._clone(child, copy)
        return copy

    def resolve(self, start: Node, path: str) -> Optional[Node]:
        if path.startswith("/"):
            return None
        node: Optional[Node] = start
        for part in [p for p in path.split("/") if p not in ("", ".")]:
            if node is None:
                return None
            if part == "..":
                node = node.parent
            elif part.startswith("%"):
                node = self.find_unique(start, part[1:])
            else:
                node = node.children.get(part)
        return node

    def find_unique(self, start: Node, name: str) -> Optional[Node]:
        # The root of an instanced scene sees that scene's own unique names first.
        stack = list(start.children.values()) if start.instance else []
        while stack:
            n = stack.pop()
            if n.unique and n.name == name and n.scene == start.instance:
                return n
            stack.extend(n.children.values())
        root = start
        while root.parent is not None and root.scene == start.scene and root.parent.scene == start.scene:
            root = root.parent
        stack = [root]
        while stack:
            n = stack.pop()
            if n.unique and n.name == name and n.scene == start.scene:
                return n
            stack.extend(n.children.values())
        return None

    def node_type(self, node: Node) -> Optional[str]:
        return node.type

    # ------------------------------------------------------------------ scripts & connections
    def _check_scripts(self, ps: ParsedScene) -> None:
        for node in ps.nodes.values():
            if not node.script:
                continue
            line = node.prop_lines.get("script", node.line)
            if node.script not in self.p.file_set:
                self.r.error("S008", ps.rel, line, f'script res://{node.script} of "{node.name}" not found')
                continue
            if not node.script.endswith(".gd") or self.db is None:
                continue
            chain, base = self.p.script_chain(node.script)
            if base is None:
                if chain and chain[-1].extends and "." not in chain[-1].extends:
                    self.r.error("S008", ps.rel, line, f'script res://{node.script} extends unknown class "{chain[-1].extends}"')
                continue
            ntype = node.type
            if ntype and self.db.has(ntype) and not self.db.is_a(ntype, base):
                self.r.error("S008", ps.rel, line, f'script res://{node.script} extends {base}, but node "{node.name}" is a {ntype}')

    def _signals_of(self, node: Node) -> Optional[set[str]]:
        out: set[str] = set()
        if node.script and node.script.endswith(".gd"):
            out |= self.p.script_signals(node.script)
        if node.type and self.db and self.db.has(node.type):
            out |= set(self.db.signals(node.type))
        elif node.type:
            return None
        return out

    def _methods_of(self, node: Node) -> Optional[set[str]]:
        out: set[str] = set()
        if node.script and node.script.endswith(".gd"):
            out |= self.p.script_functions(node.script)
        if node.type and self.db and self.db.has(node.type):
            out |= set(self.db.methods(node.type))
        elif node.type:
            return None
        return out

    def _check_connections(self, ps: ParsedScene, root: Node) -> None:
        for s in ps.sections:
            if s.tag != "connection":
                continue
            sig, src, dst, method = (s.attrs.get(k, "") for k in ("signal", "from", "to", "method"))
            if not all([sig, src, dst, method]):
                self.r.error("S009", ps.rel, s.line, "connection needs signal, from, to and method")
                continue
            src_node = self.resolve(root, src)
            dst_node = self.resolve(root, dst)
            if src_node is None:
                self.r.error("S009", ps.rel, s.line, f'connection from "{src}": node not found')
            if dst_node is None:
                self.r.error("S009", ps.rel, s.line, f'connection to "{dst}": node not found')
            if src_node is not None:
                sigs = self._signals_of(src_node)
                if sigs is not None and sig not in sigs:
                    self.r.error("S009", ps.rel, s.line, f'"{src}" ({src_node.type}) has no signal "{sig}"')
            if dst_node is not None:
                methods = self._methods_of(dst_node)
                if methods is not None and method not in methods:
                    where = f"res://{dst_node.script}" if dst_node.script else dst_node.type
                    self.r.error("S009", ps.rel, s.line, f'method "{method}" not found in {where} (target "{dst}")')

    def _check_node_refs(self, ps: ParsedScene) -> None:
        root = self._expanded.get(ps.rel)
        if root is None:
            return
        for node in ps.nodes.values():
            if not node.script or not node.script.endswith(".gd") or node.script not in self.p.file_set:
                continue
            target = self.resolve(root, node.path)
            if target is None:
                continue
            info = self.p.script(node.script)
            if info is None:
                continue
            for line, kind, path in info.node_refs:
                if line in info.ignored_lines or not path or path.startswith("/"):
                    continue
                found = self.find_unique(target, path) if kind == "%" else self.resolve(target, path)
                if found is None:
                    shown = f"%{path}" if kind == "%" else (f'get_node("{path}")' if kind == "get_node" else f"${path}")
                    self.r.error("S010", node.script, line, f'{shown} does not exist in {ps.rel} '
                                 f'(script is on node "{node.path}")')

    def _check_properties(self, ps: ParsedScene) -> None:
        if self.db is None:
            return
        for node in ps.nodes.values():
            if node.from_instance:
                continue
            ntype = node.type
            if not ntype or not self.db.has(ntype):
                continue
            known = self.db.properties(ntype)
            script_vars = self.p.script_members(node.script) if node.script and node.script.endswith(".gd") else set()
            for key, line in node.prop_lines.items():
                if "/" in key or key in SKIP_NODE_PROPS or key in known or key in script_vars:
                    continue
                self.r.warning("S013", ps.rel, line, f'{ntype} "{node.name}" has no property "{key}"')
        for s in ps.sections:
            if s.tag == "sub_resource":
                typ = s.attrs.get("type", "")
            elif s.tag == "resource" and ps.tag == "gd_resource":
                typ = ps.header.get("type", "")
            else:
                continue
            if not self.db.has(typ):
                continue
            known = self.db.properties(typ)
            for key, line in s.prop_lines.items():
                if "/" in key or key in ("script", "resource_name", "resource_local_to_scene") or key in known:
                    continue
                self.r.warning("S013", ps.rel, line, f'{typ} has no property "{key}"')


def validate_scenes(project: GodotProject, report: Report, files: Optional[list[str]] = None) -> None:
    SceneValidator(project, report).validate_all(files)


def main(argv: Optional[list[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("project", nargs="?", default=None, help="project directory (default: auto-detect)")
    parser.add_argument("--files", nargs="+", help="only these files (project-relative)")
    parser.add_argument("--json", action="store_true", help="machine-readable output")
    parser.add_argument("--strict", action="store_true", help="treat warnings as errors")
    parser.add_argument("--verbose", action="store_true", help="also show notes")
    args = parser.parse_args(argv)
    root = Path(args.project) if args.project else find_project_root(Path.cwd()) or find_project_root(Path(__file__).parent)
    if root is None or not (root / "project.godot").exists():
        print("No project.godot found. Pass the project directory.", file=sys.stderr)
        return 2
    project = GodotProject(root)
    report = Report()
    if project.class_db is None:
        report.warning("S000", "", 0, "tools/godot_classes.json.gz missing: class checks skipped "
                       "(run tools/update_godot_classes.py)")
    files = [f.replace("res://", "") for f in args.files] if args.files else None
    validate_scenes(project, report, files)
    if args.json:
        print(report.to_json())
    else:
        report.print("validate_scenes", verbose=args.verbose)
    return report.exit_code(args.strict)


if __name__ == "__main__":
    sys.exit(main())
