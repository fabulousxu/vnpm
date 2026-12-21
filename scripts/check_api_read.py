"""Compare libnpmfund.read on actual projects, without any package-manager fallback."""

import json
from pathlib import Path
import subprocess
import tempfile

from check_cli import Case, fixture, snapshot
from check_fund import funded_packages
from check_ls import files, installed
from reference import ROOT, isolated_env
from test_ports import guard


def cases():
    url = "https://example.invalid/funding"
    tree = funded_packages()
    project = dict(name="root", workspaces=["packages/*"], dependencies={"a": "*", "q": "*"})
    packages = {"": project, "packages/a": dict(name="a", funding=url, dependencies={"p": "*"}),
                "packages/b": dict(name="b", funding=[url], devDependencies={"q": "*"}),
                "node_modules/p": dict(name="p", funding=url, version="1.0.0"),
                "node_modules/q": dict(name="q", funding={"url": url}, version="1.0.0")}
    links = {"project/node_modules/" + n: "../packages/" + n for n in ("a", "b")}
    yield "funded", Case("", files=files(tree))
    yield "workspace", Case("", files=files(packages), links=links)
    yield "unlinked", Case("", files=files(packages))
    yield "empty", Case("")
    yield "bad", Case("", files={"project/package.json": "{"})
    yield "numeric", Case("", files=files({"": dict(name="doc", dependencies={"a": 1})}))
    yield "duplicate", Case("", files=files({**packages, "packages/c": dict(name="a")}))
    yield "conflict", Case("", files=files({"": dict(name="doc", dependencies={"a": "1"}, overrides={"a": "2"})}))
    yield "alias", Case("", files=files({k: {**v, "funding": url} for k, v in installed().items()}))
    yield "future", Case("", files={**files(tree), "project/package-lock.json": '{"lockfileVersion":5}'})
    yield "invalid", Case("", files={**files(tree), "project/package-lock.json": "{",
                                      "project/node_modules/.package-lock.json": "{"})
    yield "hidden", Case("", files={
        **files({"": dict(name="root", dependencies={"x": "*"}),
                 "node_modules/x": dict(name="x", funding=url, version="1.0.0")}),
        "project/node_modules/.package-lock.json": json.dumps({
            "lockfileVersion": 3, "packages": {"node_modules/x": dict(version="1.0.0", funding=url+"/cached")}})})
    yield "stale", Case("", files={
        **files(tree), "project/node_modules/.package-lock.json": '{"lockfileVersion":3,"packages":{}}'})
    yield "paths", Case("", files={"project/plain": "", "project/named/package.json":
                                   json.dumps(dict(version="1.0.0", funding=url))},
                        links={"project/broken": "missing", "project/symlink": "named"})
    yield "loop", Case("", files=files({"": dict(name="loop", dependencies={"loop": "*"}, funding=url)}),
                       links={"project/node_modules/loop": ".."})
    yield "custom", Case("", files={
        **files(tree), "project/.npm-extension.cjs": "require('node:fs').writeFileSync('ran-extension', 'unexpected')\nthrow new Error('must not run')\n"})


def inputs(projects):
    for name, path in projects.items():
        if name == "custom":
            # Deliberately do not execute the synthetic extension on either side.
            yield {"path": path, "ignoreExtension": True}
            continue
        for opts in [{}, {"countOnly": True}, {"global": True}, {"forceActual": True},
                     {"ignoreMissing": True}, {"legacyPeerDeps": True, "installLinks": True},
                     {"workspaces": ["a"]}, {"workspaces": ["a", "b"]}, {"workspaces": ["missing"]},
                     {"installStrategy": "linked"}, {"workspaces": [], "lockfileVersion": 2},
                     {"registry": "https://mirror.example.test////", "packumentCache": {}}]:
            yield {"path": path, **opts}
    for item in ["missing", "missing/nested", "plain", "plain/x", "broken", "symlink"]:
        for opts in [{}, {"forceActual": True}, {"global": True}, {"ignoreExtension": True}]:
            yield {"path": projects["paths"] + "/" + item, **opts}
    for opts in [{"registry": 1}, {"cache": True}, {"saveType": "bogus"}, {"lockfileVersion": "1"},
                 {"workspaces": ["a"], "global": True}]:
        yield {"path": projects["empty"], **opts}


def check_api_read(npm):
    with tempfile.TemporaryDirectory(prefix="vnpm-api-fund-") as td:
        root = Path(td)
        env = isolated_env(root)
        projects = {}
        for name, case in cases():
            path = root / name
            path.mkdir()
            cwd, _ = fixture(case, path, isolated_env)
            projects[name] = str(cwd)
        trials = list(inputs(projects))
        before = snapshot(root)
        command = ["node", "--no-global-search-paths", ROOT / "scripts/js/funding-read.cjs", npm]
        # Global edges follow filesystem completion order. The first open
        # failure for a non-directory can be either lockfile. Concurrent
        # stale checks can name any missing package. Preserve exact order
        # using one libuv worker on both sides of those cases.
        jobs = [x for x in trials if x["path"] == projects["funded"]]
        reports = []
        for ordered in (False, True):
            batch = [x for x in trials
                     if bool(x.get("global") or x["path"].endswith("/plain") or
                             (x["path"] == projects["stale"] and not x.get("forceActual"))) == ordered]
            payload = dict(trials=batch, jobs=jobs, custom=projects["custom"])
            result = subprocess.run(guard([], command), cwd=root / "project", capture_output=True,
                                    env=dict(env, UV_THREADPOOL_SIZE="1") if ordered else env,
                                    input=json.dumps(payload).encode(), timeout=120)
            if result.returncode or result.stderr:
                raise AssertionError((result.returncode, result.stdout, result.stderr))
            report = json.loads(result.stdout)
            if report["count"] != len(batch) + 4 or report["concurrent"] != len(jobs):
                raise AssertionError(report)
            reports.append(report)
        if len(trials) != 210 or reports != [
                {"count": 179, "failed": 61, "concurrent": 12},
                {"count": 39, "failed": 9, "concurrent": 12}]:
            raise AssertionError(reports)
        if snapshot(root) != before:
            raise AssertionError("fund.read changed the input filesystem")
        print(f"JS funding read: {reports} actual, memoized and concurrent calls checked.")
