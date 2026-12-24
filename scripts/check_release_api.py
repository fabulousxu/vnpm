"""Compare relocated private workspace exports and consumer calls with pinned npm."""

import json
from pathlib import Path
import shutil
import tempfile
import tomllib

from check_cli import Case, fixture
from check_trace import execute
from check_workspace_api import compare_surface, inventory, surface
from reference import BIN, ROOT, isolated_env


def consumer():
    manifest = {"name": "sample", "version": "1.0.0", "description": "local project"}
    project = {**manifest, "dependencies": {"leaf": "^1.0.0"}}
    files = {
        "project/package.json": json.dumps(project) + "\n",
        "project/node_modules/leaf/package.json": '{"name":"leaf","version":"1.2.3"}\n',
    }
    for i, folder in enumerate(("before", "after")):
        files[f"project/{folder}/package.json"] = json.dumps(manifest, indent=2) + "\n"
        files[f"project/{folder}/index.js"] = f"module.exports = {i}\n"
    return Case([], files=files, env={"UV_THREADPOOL_SIZE": "1"})


def consumer_calls(reference, root, base, raw):
    raw.mkdir()
    runs = []
    workspace = base / "调用项目 with spaces"
    for label, app in (("reference", reference), ("installed", root)):
        workspace.mkdir()
        cwd, env = fixture(consumer(), workspace, isolated_env)
        entry = ["node", "--no-global-search-paths", ROOT / "scripts/js/installed-workspaces.cjs"]
        result = execute(entry, [label, str(app)], cwd, env, raw / label)
        if result[0] != 0 or result[2]:
            raise AssertionError((raw, label, result[:3]))
        runs.append(result[:4])
        shutil.rmtree(workspace)
    if runs[0] != runs[1]:
        fields = [field for field, left, right in zip(
            ("exit", "stdout", "stderr", "files"), *runs, strict=True) if left != right]
        raise AssertionError(("installed consumer mismatch", raw, fields))
    changed = json.loads(runs[1][3]["project/after/package.json"][2])
    if changed["version"] != "1.1.0":
        raise AssertionError(("installed version change", raw))


def verify_workspaces(reference, root, base):
    folder = BIN.parent / "release-raw"
    folder.mkdir(parents=True, exist_ok=True)
    raw = Path(tempfile.mkdtemp(prefix="api-", dir=folder))
    print(f"Installed workspace evidence at {raw}.", flush=True)
    with tempfile.TemporaryDirectory(dir=base) as tmp:
        versions = inventory(reference, isolated_env(Path(tmp)))
    original = surface(reference, raw / "reference")
    installed = surface(root, raw / "installed")
    with (ROOT / "lakefile.toml").open("rb") as handle:
        version = tomllib.load(handle)["version"]
    count = compare_surface(original, installed, versions, version)
    consumer_calls(reference, root, base, raw / "consumer")
    print(f"Installed workspaces: {len(versions)} packages, {count} descriptors and consumer calls match.")
    return count

def check_diagnostic(reference, root, launchers, base):
    from check_arborist_cli import LOCK, SIMPLE, TREE
    from tree_doctor import Measured, compare, run

    command = launchers / "vnpm-arborist"
    if not command.is_symlink() or command.resolve() != root / "bin/vnpm-arborist":
        raise AssertionError(("incorrect Arborist command", command))
    raw = Path(tempfile.mkdtemp(prefix="installed-arborist-", dir=BIN.parent / "release-raw"))
    source = ["node", "--no-global-search-paths", reference / "workspaces/arborist/bin/index.js"]
    cases = [
        Case("version", files=SIMPLE), Case("help", files=SIMPLE), Case("unknown", files=SIMPLE),
        Case("actual --loglevel=info", files=TREE), Case("virtual --loglevel=info", files=LOCK),
        Case("virtual --loglevel=silent", files=SIMPLE),
    ]
    for index, case in enumerate(cases):
        project = base / "diagnostic"
        expect = run(case, project, source)
        expect.archive(raw / str(index) / "reference")
        actual = run(case, project, [command])
        actual.archive(raw / str(index) / "installed")
        differences = compare(Measured(expect).normalize(), Measured(actual).normalize())
        if differences:
            raise AssertionError((raw, case, differences))
    return len(cases)
