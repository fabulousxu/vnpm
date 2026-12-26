"""test/lib/commands/outdated.js, including npm aliases and workspace dependencies."""

from functools import partial
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
from urllib.parse import unquote

from check_cli import Case
from check_ls import files
from check_tree_commands import snapshots
from check_view import packument
from mock_registry import Registry, Reply, compare_results, run_cli
from reference import BIN
from test_ports import guard


def root(spec="^1", version="1.0.0", category="dependencies", key="p", name=None):
    packages = {"": {"name": "sample", category: {key: spec}}}
    if version is not None:
        packages["node_modules/" + key] = {"name": name or key, "version": version}
    return files(packages)


def route(url, method, path, headers, data):
    name = unquote(path.split("/")[-1])
    doc = packument(name)
    doc["homepage"] = "https://example.invalid/" + name
    doc["time"] = {"1.0.0": "2012-01-01T12:00:00Z", "1.2.0": "2019-01-01T09:00:00Z",
                   "2.0.0": "2098-01-01T12:00:00Z", "3.0.0-beta.1": "2099-01-01T00:00:00Z"}
    return Reply(doc)


def workspaces(cmd):
    pkgs = {"": {"name": "root", "workspaces": ["pkgs/*"], "dependencies": {"p": "1"}},
            "pkgs/a": {"name": "aa", "version": "1.0.0", "dependencies": {"p": "1.0.0"}},
            "pkgs/b": {"name": "@org/b", "version": "2.0.0", "dependencies": {"p": "*"}},
            "pkgs/c": {"name": "cc", "version": "3.0.0"},
            "node_modules/p": {"name": "p", "version": "1.0.0"}}
    return Case(cmd, files=files(pkgs), links={"project/node_modules/aa": "../pkgs/a",
                                               "project/node_modules/@org/b": "../../pkgs/b",
                                               "project/node_modules/cc": "../pkgs/c"})


def cases():
    for flags in ["", "--long", "-p", "-lp", "--json", "-l --json", "--color=always --long"]:
        for deps in [root(), root("1.0.0"), root(version=None), root("npm:p@^1", key="alias", name="p"),
                     root("npm:@org/p", key="alias", name="@org/p"), root("*", "2.0.0"), root(key="@org/p")]:
            yield Case(f"outdated {flags}", files=deps), route
    for kind in ["dependencies", "peerDependencies", "devDependencies", "optionalDependencies"]:
        for current in [None, "1.2.0"]:
            for flags in ["-l --json", "--omit=dev", "--omit=optional --omit=peer"]:
                yield Case(f"outdated {flags}", files=root(category=kind, version=current)), route
    for spec in ["^99", "not-there", "1.2.0", "next", "old", "npm:p", "npm:p@^2",
                 "git+https://example.invalid/a.git", "file:./thing", "invalid range", "https://example.invalid/t.tgz"]:
        yield Case("outdated -l --json", files=root(spec)), route
    for flags in ["p", "q", "p@1.0.0", "p p", "--json --long --parseable", "--all", "--package-lock-only",
                  "--offline", "--offline --json", "--no-workspaces", "-w absent", "--before=invalid",
                  "--before=2020-01-01", "--enjoy-by=2020-01-01", "--tag=old", "--before=2011-03-10",
                  "--before=2018-01-01 --min-release-age=1", "--min-release-age=1",
                  "--min-release-age=2 --min-release-age-exclude=p", "--min-release-age=0"]:
        yield Case(f"outdated {flags}", files=root()), route
    for pattern in ["p", "alias", "!p", "!q", "#p", "@(p)", "*", "q,p", "?", "[a-z]", "q", "p*", "p/**", "*/**", "**/p/**", "p/**/**",
                    "[!]", "[^]", "[[:lower:]]", "{a..s}", "p/../q", "q/../p"]:
        yield Case(["outdated", "--before=2016-01-01", "--min-release-age-exclude=" + pattern],
                   files=root("npm:p@^1", key="alias", name="p")), route
    for pattern in ["*", "**", "@org/*", "@org/p", "@other/*", "@org/p --min-release-age-exclude=x",
                    "@org/p/**", "@org/**", "**/p/**", "@org/**/p"]:
        yield Case(f"outdated --min-release-age=2 --min-release-age-exclude={pattern}", files=root(key="@org/p")), route
    for content, cmd in [("before=2015-01-01", "--min-release-age=1"),
                         ("min-release-age=2", "--before=2016-01-01"),
                         ("before=2015-01-01", "--min-release-age=0")]:
        yield Case("outdated " + cmd, files=root() | {"project/.npmrc": content + "\n"}), route
    for flags in ["", "-l", "-lp", "-l --json", "--no-workspaces", "-w aa", "-w @org/b",
                  "-w aa --include-workspace-root", "-w cc --json", "--workspaces", "--all", "p --json",
                  "-w aa --all --color=always", "-w aa --json", "--workspaces --long --color=always"]:
        yield workspaces("outdated " + flags), route
    nested = {"": {"name": "project", "dependencies": {"p": "1"}},
              "node_modules/p": {"name": "p", "version": "1.0.0", "dependencies": {"q": "1"}},
              "node_modules/q": {"name": "q", "version": "1.0.0"}}
    for flags in ["", "q", "q -l --json", "-a --long --json --maxsockets=1", "-a -lp --maxsockets=1"]:
        yield Case("outdated " + flags, files=files(nested)), route
    for flags in ["-g", "-g --json", "-g -lp", "-g p --long", "-g p --json"]:
        yield Case("outdated " + flags, files={"prefix/lib/node_modules/p/package.json":
                   json.dumps({"name": "p", "version": "1.0.0"})}), route
    for reply in [Reply({"name": "p", "versions": {}}), Reply({}), Reply(b"bad"),
                  Reply(packument()), Reply(packument() | {"homepage": None}),
                  Reply(packument(), headers={"npm-notice": "test", "cache-control": "no-store"}),
                  Reply(packument(), headers={"cache-control": "public, max-age=60"})] + [
                      Reply({"error": "unavailable"}, status) for status in [401, 403, 404, 429, 500]]:
        for flags in ["", "--json --long"]:
            yield Case("outdated " + flags, files=root()), reply


def snapshot_packages(workspace):
    def manifest(name, version="1.0.0", **fields):
        return json.dumps({"name": name, "version": version, **fields}, indent=2)
    p = {
        "node_modules/cat": manifest("cat", dependencies={"dog": "2.0.0"}),
        "node_modules/cat/node_modules/dog": manifest("dog", "2.0.0"),
        "node_modules/dog": manifest("dog", "1.0.1"),
        "node_modules/chai": manifest("chai"),
        "node_modules/zeta": manifest("zeta"),
    }
    links = {}
    if workspace:
        p[""] = manifest("workspaces-project", workspaces=["packages/*"], dependencies={"dog": "^1.0.0"})
        p["node_modules/foo"] = manifest("foo", dependencies={"chai": "^1.0.0"})
        for name, deps in (("a", ["b", "cat", "foo"]), ("b", ["zeta"]), ("c", ["theta"]),
                           ("d", ["theta"]), ("e", ["theta"])):
            p["packages/" + name] = manifest(name, dependencies=dict.fromkeys(deps, "^1.0.0"))
            links["prefix/node_modules/" + name] = "../packages/" + name
    else:
        p[""] = manifest("delta", dependencies=dict.fromkeys(("cat", "dog", "theta"), "^1.0.0"),
                         devDependencies={"zeta": "^1.0.0"}, optionalDependencies={"lorem": "^1.0.0"},
                         peerDependencies={"chai": "^1.0.0"})
    return p, links


def snapshot_case(cmd, workspace):
    p, links = snapshot_packages(workspace)
    links["tools/node"] = shutil.which("node")
    data = {str(Path("prefix") / key / "package.json"): text for key, text in p.items()}
    return Case("outdated --maxsockets=1 " + cmd, cwd="prefix", files=data, links=links,
                env={"PATH": "{BASE}/tools", "npm_config_prefix": "{BASE}/global",
                     "npm_config_globalconfig": "{BASE}/global/etc/npmrc"})


def snapshot_route(url, method, path, headers, body, *, full_only=()):
    name = path.removeprefix("/")
    if method != "GET" or body or headers["npm-command"] != "outdated":
        raise AssertionError("unexpected outdated operation")
    if name in full_only and headers["accept"] != "application/json":
        return Reply({"error": "full metadata required"}, 404)
    return snapshot_document(name)


def snapshot_document(name):
    if name not in ("cat", "chai", "dog", "theta"):
        return Reply({"error": "missing"}, 404)
    latest = "2.0.0" if name == "dog" else "1.0.1"
    versions = {v: {"version": v} for v in ("1.0.1", latest)}
    if name == "cat":
        versions[latest]["dependencies"] = {"dog": "2.0.0"}
    return Reply({"name": name, "dist-tags": {"latest": latest}, "versions": versions})


def request_chains(records, names, label, full_only):
    # npm schedules independent reads concurrently and retries a compact
    # 404 with a full packument. Repeated upstream runs swap /chai with
    # /dog and move /zeta relative to /b, even with --maxsockets=1. Keep
    # the full observed order on disk and require both complete phases.
    chains = {name: [] for name in names}
    for record in records:
        chains[record[1].removeprefix("/")].append(record)
    compact = "application/vnd.npm.install-v1+json; q=1.0, application/json; q=0.8, */*"
    failed = [name for name in names if name in full_only or snapshot_document(name).status == 404]
    if [r[2]["accept"] for r in records] != [compact] * len(names) + ["application/json"] * len(failed):
        raise AssertionError(("compact requests must precede every retry", label, records))
    if label == "vnpm" and [r[1] for r in records] != ["/" + n for n in [*names, *failed]]:
        raise AssertionError(("unstable Lean traversal", records))
    for name, chain in chains.items():
        accepts = [compact] + (["application/json"] if name in failed else [])
        if [r[2]["accept"] for r in chain] != accepts:
            raise AssertionError((name, chain))
    return chains


def injected_omit(npm, isolated_env, expected):
    # The mock injects flatOptions.omit after CLI validation. Feed the same
    # graph and explicit E404s to the actual Lean selector and renderer.
    packages, _ = snapshot_packages(False)
    packages = {key: json.loads(value) for key, value in packages.items()}
    documents = {}
    for name in ("cat", "chai", "dog", "theta", "lorem", "zeta"):
        reply = snapshot_document(name)
        documents[name] = reply.body if reply.status == 200 else None
    cases = [(["dev", "peer"], ["cat", "dog", "theta", "lorem"]),
             (["prod"], ["chai", "cat", "dog", "lorem", "zeta"])]
    inputs = [json.dumps([packages, documents, omit]) for omit, _ in cases]
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        env = isolated_env(Path(tmp))
        env["PATH"] = str(Path(tmp) / "tools")
        actual = json.loads(subprocess.check_output(guard([], [BIN / "dataProbe", "outdated"]),
                            input=json.dumps(inputs).encode(), cwd=npm, env=env, timeout=30))
    for (omit, names), result in zip(cases, actual, strict=True):
        key = "should display outdated deps outdated" + "".join(" --omit=" + kind for kind in omit)
        if result != [names, 1, expected[key].decode(), ""]:
            raise AssertionError((key, result, expected[key]))


def check_outdated_snapshots(npm, binary, isolated_env):
    expected = snapshots("outdated")
    cases = [
        ("--omit=dev --omit=peer --color=always", False, "should display outdated deps outdated --omit=dev --omit=peer",
         ("cat", "dog", "theta", "lorem")),
        ("--omit=prod --color=always", False, "should display outdated deps outdated",
         ("chai", "cat", "dog", "theta", "lorem", "zeta")),
        ("--workspace=a --parseable", True, "workspaces should display parseable results filtered by ws",
         ("b", "cat", "foo", "zeta")),
        ("--workspace=a --all", True, "workspaces should display nested deps when filtering by ws and using --all",
         ("dog", "chai", "b", "cat", "foo", "zeta")),
        ("--workspace=c", True, "workspaces should display missing deps when filtering by ws", ("theta",)),
    ]
    # A full metadata retry can recover a row. Exercise both a mixed batch
    # and a workspace with a missing dependency, keeping the original cases.
    samples = [(case, ()) for case in cases] + [(cases[0], ("cat", "dog")), (cases[-1], ("theta",))]
    with Registry(snapshot_route) as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        root = Path(tmp) / "fixture"
        for i, ((args, workspace, key, names), full_only) in enumerate(samples):
            server.route = partial(snapshot_route, full_only=full_only)
            case = snapshot_case(args, workspace)
            results = []
            for label, cmd in (("npm", ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]),
                               ("vnpm", [binary])):
                r = run_cli(server, root, case, guard([server.server.server_port], cmd), isolated_env)
                raw = BIN.parent / "outdated-raw" / f"snapshot-{i}-{label}"
                raw.mkdir(parents=True, exist_ok=True)
                (raw / "stdout").write_bytes(r.stdout)
                (raw / "stderr").write_bytes(r.stderr)
                (raw / "requests.json").write_text(json.dumps(
                    [(m, p, h, b.hex()) for m, p, h, b in r.requests]))
                output = expected[key].replace(b"{CWD}", str(root).encode())
                if r.code != 1 or r.stdout != output:
                    raise AssertionError((label, args, r.code, r.stdout, output))
                if "--omit=prod" in args:
                    if b'omit="prod" set in command line options' not in r.stderr:
                        raise AssertionError((label, args, r.stderr))
                elif r.stderr:
                    raise AssertionError((label, args, r.stderr))
                results.append((*r.result()[:4], request_chains(r.requests, names, label, full_only)))
                shutil.rmtree(root)
            compare_results(f"outdated {args}", *results)
    injected_omit(npm, isolated_env, expected)
    print(f"outdated: {len(samples)} CLI cases and 2 injected omit cases match pinned TAP output.")
