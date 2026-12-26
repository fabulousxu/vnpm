"""A read-only snapshot for the unmodified large-install smoke tests.

An index binds metadata responses to their original bytes. The pinned v3
lock independently constrains every locked tarball. No missing request is
forwarded to the public registry, and no package code is imported here.
"""

import argparse
from dataclasses import dataclass
import hashlib
import io
import json
from pathlib import Path, PurePosixPath
import re
import tarfile
from urllib.parse import unquote

from check_smoke_inputs import (GROUPS, PACKAGE, PROJECT, REGISTRY, archive, document,
                                git, integrity, lock_inventory, root_rows)
from mock_registry import Reply
from reference import REVISION, ROOT, SOURCE


PINNED_INDEX = ROOT / 'Tests/Fixtures/Smoke/index.json'


def baseline():
    project, lock = [document(git("cat-file", "blob", REVISION + ":" + PROJECT + file))
                     for file in ("package.json", "package-lock.json")]
    if lock["lockfileVersion"] != 3 or set(project) != {"name", "version", *GROUPS}:
        raise ValueError("unexpected installation or lifecycle settings in smoke project")
    if any(project[group] != lock["packages"][""][group] for group in GROUPS):
        raise ValueError("inconsistent smoke lock")
    return project, lock["packages"]


def metadata_path(name):
    if not re.fullmatch(PACKAGE, name, re.ASCII):
        raise ValueError(f"unexpected package name {name!r}")
    return "/" + name.replace("/", "%2f")


def metadata_name(path):
    name = unquote(path[1:])
    if metadata_path(name) != path.replace("%2F", "%2f"):
        raise ValueError(f"non-canonical metadata route {path!r}")
    return name


def digest(data):
    return hashlib.sha256(data).hexdigest()


def blob(root, route):
    key = digest(route.encode("ascii"))
    return root / key if route.endswith(".tgz") and "/-/" in route else root / "full" / key


def regular(path):
    if path.resolve(strict=True) != path or not path.is_file():
        raise ValueError(f"snapshot file is not an ordinary unlinked path: {path}")
    return path.read_bytes()


def inspect_tar(data, name, version):
    """Read the manifest and entry metadata without extracting to the host."""
    seen, hooks = {}, {}
    manifest = None
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as reader:
        for item in reader:
            path = PurePosixPath(item.name)
            if (not path.parts or path.is_absolute() or ".." in path.parts or "\\" in item.name
                    or not (item.isfile() or item.isdir())):
                raise ValueError(f"unsupported tar entry in {name}: {item.name}")
            if item.isdir():
                continue
            target = "/".join(path.parts[1:])
            if not target:
                raise ValueError(f"no destination for {item.name}")
            # webpack-cli includes both ./lib/index.js and lib/index.js.
            # Their mode and contents must agree before either can be served.
            original = seen.setdefault(target, item)
            if original is not item:
                if (original.mode != item.mode or original.size != item.size or
                        reader.extractfile(original).read() != reader.extractfile(item).read()):
                    raise ValueError(f"conflicting tar entries in {name}: {target}")
            if target == "package.json":
                manifest = json.loads(reader.extractfile(item).read())
            if target == "binding.gyp":
                hooks["binding.gyp"] = True
    if not manifest or (manifest.get("name"), manifest.get("version")) != (name, version):
        raise ValueError(f"archive identity mismatch for {name}@{version}")
    for event in ("preinstall", "install", "postinstall"):
        command = manifest.get("scripts", {}).get(event)
        if command:
            hooks[event] = command
    return hooks


@dataclass(frozen=True)
class Entry:
    path: Path
    sha256: str
    content_type: str

    def data(self):
        data = regular(self.path)
        if digest(data) != self.sha256:
            raise ValueError(f"snapshot changed: {self.path.name}")
        return data


def manifest_entries(packages):
    return {row["resolved"].removeprefix(REGISTRY): (row["name"], row["version"], row["integrity"])
            for row in lock_inventory(packages, {})}


def read_metadata(root, name, sha):
    path = metadata_path(name)
    entry = Entry(blob(root, path), sha, "application/json")
    data = document(entry.data())
    if data.get("name") != name or not isinstance(data.get("versions"), dict):
        raise ValueError(f"unexpected metadata for {name}")
    return path, entry, data


def encode_index(root, extra=None):
    metadata = {}
    for path in sorted((root / "full").iterdir()):
        raw = regular(path)
        name = document(raw)["name"]
        if name in metadata or path != blob(root, metadata_path(name)):
            raise ValueError(f"misplaced metadata: {name}")
        metadata[name] = digest(raw)
    selected = []
    if extra is not None:
        project, packages = baseline()
        if (extra["lockfileVersion"] != 3 or
                any(extra["packages"][""].get(key) != value for key, value in project.items())):
            raise ValueError("supplement must be resolved from the unmodified project")
        locked = manifest_entries(packages)
        for path, (name, version, sri) in manifest_entries(extra["packages"]).items():
            if path not in locked:
                selected.append([name, version, sri])
            elif (name, version, sri) != locked[path]:
                raise ValueError(f"conflicting locks: {name}@{version}")
    index = {"revision": REVISION, "metadata": metadata, "additional": sorted(selected)}
    return (json.dumps(index, sort_keys=True, indent=2) + "\n").encode()


def decode_index(encoded):
    index = document(encoded)
    if set(index) != {"revision", "metadata", "additional"} or index["revision"] != REVISION:
        raise ValueError("wrong snapshot baseline")
    return index


def file_plan(encoded, packages):
    """Give offline importers the source and local name of each expected blob."""
    index = decode_index(encoded)
    files = {}

    def add(route, **expected):
        key = blob(Path(), route).as_posix()
        if key in files:
            raise ValueError(f"duplicate snapshot path: {route}")
        files[key] = {"url": REGISTRY + route, **expected}

    for name, sha in index["metadata"].items():
        if not re.fullmatch("[0-9a-f]{64}", sha):
            raise ValueError(f"unexpected metadata SHA-256 for {name}")
        add(metadata_path(name), sha256=sha)
    for route, (name, version, sri) in manifest_entries(packages).items():
        if name not in index["metadata"]:
            raise ValueError(f"incomplete metadata for {name}")
        add(route, integrity=sri)
    for name, version, sri in index["additional"]:
        if name not in index["metadata"]:
            raise ValueError(f"incomplete metadata for {name}")
        route = f"/{name}/-/{name.split('/')[-1]}-{version}.tgz"
        archive(name, version, REGISTRY + route, sri, {})
        add(route, integrity=sri)
    return files


class Snapshot:
    def __init__(self, root, encoded, packages):
        index = decode_index(encoded)
        self.identity = digest(encoded)
        self.entries = {}
        self.hooks = {}
        self.missing = set()
        locked = manifest_entries(packages)
        pending = {name for name, _, _ in locked.values()}
        additions = {}
        for name, version, sri in index["additional"]:
            key = (name, version)
            if key in additions:
                raise ValueError(f"duplicate supplemental archive: {name}@{version}")
            additions[key] = sri
            pending.add(name)
        for name, sha in index["metadata"].items():
            path, entry, doc = read_metadata(root, name, sha)
            self.entries[path] = entry
            pending.discard(name)
            for (pkg, version), sri in additions.items():
                if pkg != name:
                    continue
                declared = doc["versions"][version]
                dist = declared["dist"]
                if (declared["name"], declared["version"], dist["integrity"]) != (name, version, sri):
                    raise ValueError(f"supplement does not match metadata: {name}@{version}")
                row = archive(name, version, dist["tarball"], sri, {})
                key = row["resolved"].removeprefix(REGISTRY)
                if key in locked:
                    raise ValueError(f"duplicate supplemental URL: {key}")
                locked[key] = name, version, sri
        if pending:
            raise ValueError(f"incomplete metadata for {sorted(pending)}")
        for route, (name, version, sri) in locked.items():
            path = blob(root, route)
            data = regular(path)
            if integrity(data) != sri:
                raise ValueError(f"archive digest differs: {route}")
            hooks = inspect_tar(data, name, version)
            if hooks:
                self.hooks[route] = hooks
            self.entries[route] = Entry(path, digest(data), "application/octet-stream")

    def reply(self, path):
        key = path if path in self.entries else path.replace("%2F", "%2f")
        entry = self.entries.get(key)
        if entry is None:
            self.missing.add(path)
            return Reply({"error": "unavailable in large-install snapshot"}, 404)
        return Reply(entry.data(), headers={"content-type": entry.content_type, "cache-control": "public, max-age=300"})

    def unlisted(self, project, packages):
        """A tag lookup is diagnostic and does not simulate peer placement."""
        def dispatch(_, method, path, headers, body):
            return self.reply(path)

        rows = root_rows(project, packages, {}, {}, dispatch)
        return [{"name": row["name"], "spec": row["spec"], "type": row["kind"]} for row in rows
                if not row["endpoint"].get("archive", {}).get("matched")]

    def summary(self):
        return {"sha256": self.identity,
                "metadata": sum(v.content_type == "application/json" for v in self.entries.values()),
                "archives": sum(v.content_type == "application/octet-stream" for v in self.entries.values()),
                "lifecycle": self.hooks, "missing": sorted(self.missing)}


def load(root):
    project, packages = baseline()
    data = Snapshot(root, regular(root / "index.json"), packages)
    print("Large-install snapshot:", json.dumps(data.summary(), sort_keys=True), flush=True)
    print("Unresolved individual root requests:", data.unlisted(project, packages), flush=True)
    # The immutable test project grants no dependency scripts. Also require
    # manual review if the archive set gains any new lifecycle entry points.
    check_hooks(data.hooks)
    return data


def check_hooks(hooks):
    reviewed = {f"/esbuild/-/esbuild-{v}.tgz": {"postinstall": "node install.js"}
                for v in ("0.14.54", "0.19.2")}
    if hooks != reviewed:
        raise ValueError("smoke lifecycle declarations have changed since review")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path, nargs="?")
    parser.add_argument("--plan", action="store_true", help="print the pinned offline import map as JSON")
    parser.add_argument("--index", action="store_true", help="create a new index after inspecting the input bytes")
    parser.add_argument("--supplement", type=Path, help="use the additional archives from a separate resolution lock")
    args = parser.parse_args()
    if args.plan:
        if args.root or args.index or args.supplement:
            parser.error("--plan only uses the pinned index")
        print(json.dumps(file_plan(regular(PINNED_INDEX), baseline()[1]), indent=2, sort_keys=True))
        raise SystemExit(0)
    if args.root is None:
        parser.error("a local directory is required")
    folder = args.root.absolute()
    if args.index:
        if folder.resolve(strict=True) != folder or folder.is_relative_to(SOURCE):
            parser.error("the index must be written to an unlinked directory outside npm-src")
        extra = document(regular(args.supplement.absolute())) if args.supplement else None
        content = encode_index(folder, extra)
        data = Snapshot(folder, content, baseline()[1])
        with (folder / "index.json").open("xb") as stream:
            stream.write(content)
        print(json.dumps(data.summary(), sort_keys=True))
    elif args.supplement:
        parser.error("--supplement requires --index")
    else:
        load(folder)
