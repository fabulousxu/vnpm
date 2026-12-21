"""Failure details and the pending ideal-tree phases. Preserve JS frames separately."""

from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import shlex
import subprocess
import tempfile

from check_arborist_cli import manifest, pkg
from check_arborist_events import Operations, SIMPLE, MEMBERS
from check_cli import Case, worker_count
from reference import BIN, isolated_env
from test_ports import guard
from tree_doctor import pair


LAUNCH = ("module.exports commands.<computed> Object.<anonymous> Module._compile Object..js "
          "Module.load Module._load wrapModuleLoad")
LOAD = "cacheFetch fetch RegistryFetcher.packument RegistryFetcher.manifest "
ADD = "Promise.all #add #applyUserRequestsToNode #applyUserRequests"
PARSE = "parse PackageJson.fromJSON PackageJson.load PackageJson.normalize #initTree Arborist.buildIdealTree"
CALLS = {
    "constructor": "new " + LAUNCH + " Module.executeUserEntryPoint",
    "global": "Arborist.buildIdealTree " + LAUNCH + " Module.executeUserEntryPoint",
    "name": "#parseSettings Arborist.buildIdealTree " + LAUNCH,
    "root": "lstat #rootNodeFromPackage #initTree Arborist.buildIdealTree",
    "folder": "open readFile read PackageJson.load PackageJson.normalize / " + ADD,
    "cache": LOAD + "#fetchManifest #nodeFromEdge #buildDepStep Arborist.buildIdealTree",
    "tag": LOAD + "/ " + ADD + " Arborist.buildIdealTree",
    "invalid": "invalidTagName fromRegistry resolve npa / Array.map #add #applyUserRequestsToNode "
               "#applyUserRequests Arborist.buildIdealTree",
    "json": PARSE + " JSON.parse parseJson parseJsonError " + PARSE,
}


def problems():
    for kind, words in [
        ("global", ["--global"]), ("name", ["--rm=x@1", "--update=x@2"]),
        ("root", ["./absent"]), ("constructor", ["--add=../p --save-type=bad"]),
        ("folder", ["--add=./no", "--add=../p", "--add=./a\\'b", "'--add=./two words'"]),
        ("cache", ["--add=p", "--add=x@3"]), ("tag", ["--add=p@next"]),
        ("invalid", ["--add=bad??", "--add=p@%"]),
    ]:
        for arg in words:
            yield kind, SIMPLE, arg
    for text in ["{", "[", "NOT", "bad", "{]", "", '{"x":42,}', '{"x": 🐣}', '{"🐣": 1,"v" : }',
                 '["str" "str"]', '{"x":', '{"🐣":}', '{"🐣" }', "\ufeff{"]:
        yield "json", {"project/package.json": text}, ""
    for name in ("a", "b"):
        child = manifest(pkg(name, dependencies={"x": "1"}), "pkgs/" + name + "/")
        yield "cache", MEMBERS | child, ""
    yield "cache", manifest(pkg("app", dependencies={"z": "*"})), ""


def cases():
    for kind, files, cmd in problems():
        for flags in ("--quiet --timing=always", "--loglevel=info --timing", "--loglevel=silent", "--quiet"):
            yield kind, Case(f"ideal {cmd} {flags} --offline", files=files, env={"UV_THREADPOOL_SIZE": "1"})


def call_name(npm, frame):
    """Validate locations before comparing the exact call sequence."""
    frame = frame.removeprefix("async ")
    if frame in ("JSON.parse (<anonymous>)", "Array.map (<anonymous>)", "Promise.all (index 0)"):
        return frame.split()[0]
    if frame.startswith("/"):
        name, position = "/", frame
    else:
        label, mark, position = frame.rpartition(" (")
        if not mark or not position.endswith(")"):
            raise AssertionError(frame)
        name, position = label.split()[0], position[:-1]
    source, line, column = position.rsplit(":", 2)
    if not int(line) > 0 or not int(column) > 0:
        raise AssertionError(frame)
    if not source.startswith("node:internal/"):
        file = Path(source).resolve(strict=True)
        if not file.is_relative_to(npm.resolve()):
            raise AssertionError(frame)
        lines = file.read_text().splitlines()
        if int(line) > len(lines) or int(column) > len(lines[int(line)-1]) + 1:
            raise AssertionError(frame)
    return name


def checked_frames(npm, kind, content):
    names = []

    def record(m):
        names.append(call_name(npm, m[1].decode()))
        return m[2] or b""

    bare = re.sub(rb"\n(?:    |      )at ([^\n]+?)( \{)?(?=\n|$)", record, content)
    if names != CALLS[kind].split():
        raise AssertionError((names, CALLS[kind]))
    return bare


def constructor(npm, version, js, lean):
    """A synchronous throw is printed by Node even in silent mode."""
    source = npm / "workspaces/arborist/lib/arborist/index.js"
    line = source.read_bytes().splitlines()[132]
    excerpt = str(source).encode() + b":133\n" + line + b"\n      ^\n\n"
    trailer = b"\n\nNode.js " + version + b"\n"
    prefix, mark, error = js.partition(excerpt)
    if not mark or not error.endswith(trailer):
        raise AssertionError(js)
    expected = prefix + checked_frames(npm, "constructor", error[:-len(trailer)]) + b"\n"
    if expected != lean or not lean.endswith(b"Error: Invalid saveType bad\n"):
        raise AssertionError((js, lean))


def details(npm, kind, js, lean):
    # Every line of the full Node stack must occur identically in the
    # proc-log error and in the separate exception on the terminal.
    marker = b"<pid> error "
    cut = js.index(marker)
    head = js[:cut]
    log, tail = [], js[cut:]
    while tail.startswith(marker):
        row, sep, tail = tail.partition(b"\n")
        if not sep:
            raise AssertionError(js)
        log.append(row[len(marker):])
    full = b"\n".join(log) + b"\n"
    if tail.count(full) != 1:
        raise AssertionError(tail)
    body = checked_frames(npm, kind, full)
    expected = head + b"".join(marker + line for line in body.splitlines(keepends=True))
    expected += tail.replace(full, body)
    if expected != lean:
        raise AssertionError((js, expected, lean))


def check_errors(npm):
    dest = BIN.parent / "arborist-raw"
    dest.mkdir(exist_ok=True)
    root = Path(tempfile.mkdtemp(prefix="errors-", dir=dest))
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        version = subprocess.check_output(guard([], ["node", "--version"]), cwd=npm,
                                          env=isolated_env(Path(td)), timeout=40).strip()

    def verify(item):
        i, (kind, case) = item
        a, b = pair(npm, case, root / str(i))
        js, lean = Operations(a).normalize(), Operations(b).normalize()
        if js[:2] != (1, b"") or lean[:2] != js[:2] or js[3] != lean[3]:
            raise AssertionError((case, js, lean, root))
        if kind == "constructor":
            constructor(npm, version, js[2], lean[2])
        elif "--loglevel=silent" in shlex.split(case.args):
            if js[2] or lean[2]:
                raise AssertionError((case, js[2], lean[2]))
        else:
            details(npm, kind, js[2], lean[2])
        return i

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        items = list(pool.map(verify, enumerate(cases())))
    print(f"Arborist failures: {len(items)} pairs checked with JS call paths, diagnostic fields, "
          f"timer state, streams and files. Raw output at {root}.")
