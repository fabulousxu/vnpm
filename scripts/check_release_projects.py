"""Verify a relocated CLI with a fresh workspace from install through ci and pack."""

from pathlib import Path
import hashlib
import io
import json
import shutil
import subprocess
import tarfile
import tempfile
import time

from check_cli import Case, fixture, snapshot
from check_fetch import normalize_cache
from reference import BIN, isolated_env, reference_command
from test_ports import guard


PACKAGES = {"units/a": "fern", "units/b": "ignored", "units/c": "oak", "sites/é": "cafe",
            "sites/苹果": "fruit", "addons/core": "@team/core", "addons/lib": "@team/lib"}


def workspace():
    root = dict(name="garden", version="1.2.3", private=True,
                workspaces=["units/{a..c}", "sites/*", "!units/b", "addons/@(lib|core)"])
    files = {"project/package.json": json.dumps(root, indent=2) + "\n"}
    for path, name in PACKAGES.items():
        pkg = dict(name=name, version="1.0.0", license="MIT")
        if name == "oak":
            pkg["dependencies"] = {"fern": "^1.0.0"}
        if name == "fern":
            pkg["files"] = ["lib/{1..3}.js", "lib/@(a|b).js"]
            for key in ["1", "2", "3", "4", "a", "b", "c"]:
                files[f"project/{path}/lib/{key}.js"] = f"module.exports = '{key}'\n"
        files[f"project/{path}/package.json"] = json.dumps(pkg, indent=2) + "\n"
    return Case([], files=files, env={"UV_THREADPOOL_SIZE": "1"})


def commands():
    flags = ["--ignore-scripts", "--no-audit", "--no-fund", "--json"]
    return [
        ("npm", ".", ["pkg", "get", "name", "version", "--workspaces", "--json"], 0),
        ("npm", ".", ["pkg", "get", "name", "-w", "units", "-w", "sites", "--json"], 0),
        ("npm", "units/a", ["prefix"], 0),
        ("npm", ".", ["pkg", "get", "version", "-w", "ignored", "--json"], 1),
        ("npm", ".", ["install", *flags], 0),
        ("npm", ".", ["ls", "--workspaces", "--all", "--json"], 0),
        ("npm", ".", ["query", ".workspace"], 0),
        ("npm", ".", ["ci", *flags], 0),
        ("npm", "units/c", ["pkg", "get", "name", "-w", "../a", "--json"], 0),
        ("npm", ".", ["pkg", "set", "description=grown here", "-w", "units"], 0),
        ("npm", ".", ["pack", "-w", "fern", "--json", "--ignore-scripts"], 0),
        ("npm", ".", ["pkg", "delete", "description", "-w", "fern"], 0),
        ("npx", ".", ["--silent", "--call=echo installed"], 0),
    ]


def sequence(source, launchers, path, candidate, raw):
    path.mkdir()
    cwd, env = fixture(workspace(), path, isolated_env)
    results, known = [], set()
    for i, (command, relative, args, _) in enumerate(commands()):
        if candidate:
            entry = [launchers / ("v" + command)]
        else:
            entry = reference_command(source, args, command + "-cli.js")
        log = raw / str(i)
        log.mkdir(parents=True)
        (log / "command.json").write_text(json.dumps([relative, *map(str, entry), *args]))
        first = time.time_ns() // 1_000_000
        proc = subprocess.run(guard([], [*entry, *args]), cwd=cwd / relative, env=env,
                              capture_output=True, timeout=100)
        last = time.time_ns() // 1_000_000
        (log / "status").write_text(f"{proc.returncode}\n")
        (log / "stdout").write_bytes(proc.stdout)
        (log / "stderr").write_bytes(proc.stderr)
        files = snapshot(path)
        if args[0] == "pack" and "project/fern-1.0.0.tgz" in files:
            (log / "fern-1.0.0.tgz").write_bytes(files["project/fern-1.0.0.tgz"][2])
        tree = normalize_cache(files, log, first, last, known=known, pacote=True)
        results.append((proc.returncode, proc.stdout, proc.stderr, tree))
    shutil.rmtree(path)
    return results


def check_effects(results, raw):
    # Guard against vacuous agreement, e.g. two launchers that skip a write.
    selected = {name: path for path, name in PACKAGES.items() if name != "ignored"}
    lock = None
    for (_, _, args, _), (_, stdout, _, files) in zip(commands(), results, strict=True):
        if args[0] in ("install", "ci"):
            links = {"project/node_modules/" + name: ("link", "../" * (name.count("/") + 1) + path)
                     for name, path in selected.items()}
            actual = {k: v for k, v in files.items() if v[0] == "link"}
            if actual != links or "project/node_modules/ignored" in files:
                raise AssertionError((raw, args, links, actual))
            data = files["project/package-lock.json"][2]
            if args[0] == "install":
                lock = data
            elif data != lock:
                raise AssertionError((raw, "ci changed the lockfile"))
            slots = json.loads(data)["packages"]
            if set(slots) != {"", *selected.values(), *("node_modules/" + n for n in selected)}:
                raise AssertionError((raw, "unexpected lockfile slots", list(slots)))
        elif args[0] == "query":
            rows = json.loads(stdout)
            if len(rows) != len(selected) or {r["name"]: r["location"] for r in rows} != selected:
                raise AssertionError((raw, args, rows))
        elif args[:2] in (["pkg", "set"], ["pkg", "delete"]):
            edited = {"oak", "fern"} if args[1] == "set" else {"oak"}
            for path, name in PACKAGES.items():
                fields = json.loads(files["project/" + path + "/package.json"][2])
                if (name in edited) != ("description" in fields) or (
                        name in edited and fields["description"] != "grown here"):
                    raise AssertionError((raw, args, path, fields))
        elif args[0] == "pack":
            report = json.loads(stdout)["fern"]
            data = files["project/fern-1.0.0.tgz"][2]
            if report["size"] != len(data) or report["shasum"] != hashlib.sha1(data).hexdigest():
                raise AssertionError((raw, report))
            with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as archive:
                names = [f"package/lib/{key}.js" for key in "123ab"] + ["package/package.json"]
                if archive.getnames() != names or not all(member.isfile() for member in archive):
                    raise AssertionError((raw, archive.getnames()))
                for name in names:
                    path = "project/units/a/" + name.removeprefix("package/")
                    if archive.extractfile(name).read() != files[path][2]:
                        raise AssertionError((raw, name))
        elif args[0] == "--silent" and stdout != b"installed\n":
            raise AssertionError((raw, args, stdout))


def verify_projects(source, launchers, base):
    logs = BIN.parent / "release-raw"
    logs.mkdir(parents=True, exist_ok=True)
    raw = Path(tempfile.mkdtemp(prefix="workspace-", dir=logs))
    with tempfile.TemporaryDirectory(dir=base, prefix="workspace-") as temp:
        path = Path(temp) / "a project '示例'"
        expected = sequence(source, launchers, path, False, raw / "npm")
        actual = sequence(source, launchers, path, True, raw / "vnpm")
        for i, ((_, _, args, status), a, b) in enumerate(zip(commands(), expected, actual, strict=True)):
            if a[:3] != b[:3] or a[0] != status:
                raise AssertionError((raw, i, args, status, a[:3], b[:3]))
            for name in sorted(a[3].keys() | b[3].keys()):
                left, right = a[3].get(name), b[3].get(name)
                if left != right:
                    raise AssertionError((raw, i, args, name, str(left)[:400], str(right)[:400]))
        check_effects(actual, raw)
        print(f"Workspace: {len(actual)} consecutive CLI pairs and project state match; raw logs in {raw}.")
        return len(actual)
