"""Run both ideal tree builders on the same read-only project fixtures."""

from itertools import product
import json
from pathlib import Path
import subprocess
import tempfile

from check_cli import snapshot
from check_data import json_equal
from check_ideal import example, ORACLE
from check_global import global_requests
from test_ports import guard


def catalog():
    return {
        "a": {"1.0.0": {"dependencies": {"b": "1"}}, "1.5.0": {"dependencies": {"b": "2"}}, "2.0.0": {}},
        "b": {"1.0.0": {}, "2.0.0": {}}, "c": {"1.0.0": {}},
    }


def installed():
    for required, existing, b, change in product(
            ["1", "2", "*"], ["1.0.0", "2.0.0"], [None, "1.0.0", "2.0.0"],
            [{}, {"update": ["a"]}, {"rm": ["a"]}, {"add": ["c"]}, {"add": ["a@2"]}, {"update": True}]):
        nodes = {
            "node_modules/a": {"name": "a", "version": existing, **catalog()["a"][existing]},
            "node_modules/unused": {"name": "unused", "version": "1.0.0"},
        }
        if b:
            nodes["node_modules/b"] = {"name": "b", "version": b}
        yield example({"a": required}, catalog(), nodes=nodes, requests=change)


def locked():
    for req, existing, b, change, lock_version in product(
            ["*", "1", "2"], ["1.0.0", "2.0.0"], [None, "1.0.0", "2.0.0"],
            [{}, {"update": ["a"]}, {"rm": ["a"]}, {"add": ["b"]}, {"update": True}], [2, 3]):
        packages = {
            "": {"name": "app", "version": "1.0.0", "dependencies": {"a": "1"}},
            "node_modules/a": {"version": existing, **catalog()["a"][existing]},
            "node_modules/unused": {"version": "2.0.0"},
        }
        if b:
            packages["node_modules/b"] = {"version": b}
        lock = {"name": "app", "requires": True, "lockfileVersion": lock_version, "packages": packages}
        yield example({"a": req}, catalog(), lock=lock,
                      nodes={"node_modules/wrong": {"name": "wrong", "version": "3.0.0"}}, requests=change)


def legacy():
    for requires, existing, child, change, output in product(
            [True, False], ["1.0.0", "1.5.0", "2.0.0", "0.1.0"], [True, False],
            [{}, {"rm": ["a"]}, {"update": ["a"]}, {"update": True}], [None, 1, 3]):
        deps = {"a": {"version": existing}}
        if child:
            deps["b"] = {"version": "1.0.0"}
            deps["a"]["requires"] = {"b": "1"}
        lock = {"name": "app", "lockfileVersion": 1, "dependencies": deps}
        if requires:
            lock["requires"] = True
        opts = {"lockfileVersion": output} if output else {}
        repair = not change and (existing == "1.5.0" or (existing == "1.0.0" and not child))
        yield example({"a": "*"}, catalog(), lock=lock, requests=change, options=opts, repair=repair)


def disabled():
    for d in locked():
        yield dict(d, options={"packageLock": False}, nodes={
            "node_modules/a": {"name": "a", "version": "1.0.0"},
            "node_modules/excess": {"name": "excess", "version": "4.0.0"}})


def workspaces():
    for dep, common, spec, options in product(
            [True, False], ["1", "2", None], ["*", "1", "2", "file:../x"],
            [{}, {"installLinks": True}, {"legacyPeerDeps": True}, {"installStrategy": "nested"}]):
        nodes = {
            "packages/x": {"name": "x", "version": "1.0.0", "dependencies": {"c": "1"}},
            "packages/y": {"name": "y", "version": "1.0.0", "dependencies" if dep else "devDependencies":
                           {"x": spec, "b": "2"}},
        }
        docs = dict(catalog(), x={"2.0.0": {}})
        cycle = spec == "2" and options.get("installLinks") is True
        yield example({"b": common} if common else {}, docs, nodes=nodes, observeCycle=cycle,
                      extra={"workspaces": ["packages/*"]}, options=options)


def local():
    for spec, copied, peer, strategy in product(
            ["file:local", "file:./local", "./local"], [True, False], [True, False], ["nested", "hoisted"]):
        nodes = {"local": {"name": "local", "version": "1.0.0",
                           "peerDependencies" if peer else "dependencies": {"b": "1"}}}
        yield example({"local": spec}, catalog(), nodes=nodes, invalidLink=copied and spec == "file:./local", options=dict(
            installLinks=copied, installStrategy=strategy))


def selected():
    for select, root, change, present in product(
            [["x"], ["y"], ["y", "x"]], [False, True],
            [{"add": ["c"]}, {"rm": ["a"]}, {"update": ["a"]}, {"update": True}], [True, False]):
        nodes = {"packages/"+k: {"name": k, "version": "1.0.0", "dependencies": {"a": "1"}} for k in ("x", "y")}
        opts = dict(workspaces=select, includeWorkspaceRoot=root)
        kw = {}
        if present:
            packages = {**nodes, "node_modules/a": {"version": "1.0.0"}}
            for k in ("x", "y"):
                packages["node_modules/"+k] = {"link": True, "resolved": "packages/"+k}
            kw["lock"] = {"lockfileVersion": 3, "packages": packages}
        yield example({"a": "1"}, catalog(), nodes=nodes, options=opts, requests=change,
                      extra={"workspaces": ["packages/*"]}, **kw)


def check_legacy_edge(d, want, got):
    # v1 queues the original edges before fetching supplemental metadata.
    # Check both complete outcomes when the new declaration changes the graph.
    lock = d["lock"]
    deps = lock["dependencies"]
    version = deps["a"]["version"]
    req = catalog()["a"][version]["dependencies"]["b"]
    header = "old lockfile" if lock.get("requires") else "ancient lockfile"
    warn = [] if header == "old lockfile" and d["options"].get("lockfileVersion") == 1 else [
        [header, "\nThe package-lock.json file was created with an old version of npm,\n"
         "so supplemental metadata must be fetched from the registry.\n\n"
         "This is a one-time fix-up, please be patient...\n"]]

    def node(name, pkg, ver, edges, text):
        return [name, pkg, ver, None, "", "", [], False, [False]*7, edges, [text]+[None]*5, "null"]

    def graph(repaired):
        present = repaired or "b" in deps
        problem = None if repaired else "INVALID" if present else "MISSING"
        edge = ["prod", "b", req, req, "node_modules/b" if present else None, problem, False]
        a = ["prod", "a", "*", "*", "node_modules/a", None, False]
        tree = {"": node("project", "app", "1.0.0", [a], '{"a":"*"}'),
                "node_modules/a": node("a", "a", version, [edge], '{"b":"' + req + '"}')}
        if present:
            tree["node_modules/b"] = node("b", "b", req+".0.0" if repaired else "1.0.0", [], None)
        return [None, warn, tree]

    if not json_equal(want, graph(False)) or not json_equal(got, graph(True)):
        raise AssertionError((d, want, got))


def collect_disk(npm, env, binary, cases):
    with tempfile.TemporaryDirectory(dir=env["TMPDIR"]) as td:
        tmp = Path(td)
        fixtures = tmp / "fixtures"
        inputs = []
        for i, d in enumerate(cases):
            root = fixtures / str(i) / "project"
            root.mkdir(parents=True)
            for loc, pkg in {"": d["pkg"], **d.get("nodes", {})}.items():
                parent = root / loc
                if not parent.resolve().is_relative_to(root):
                    raise ValueError(loc)
                parent.mkdir(parents=True, exist_ok=True)
                (parent / "package.json").write_text(json.dumps(pkg, separators=(",", ":")))
            if "lock" in d:
                (root / "package-lock.json").write_text(json.dumps(d["lock"]))
            for loc, dest in d.get("diskLinks", {}).items():
                link = root / loc
                if not link.resolve().is_relative_to(root) or not (link.parent / dest).resolve().is_relative_to(root):
                    raise ValueError((loc, dest))
                link.parent.mkdir(parents=True, exist_ok=True)
                link.symlink_to(dest)
            inputs.append(dict(d, root=str(root)))
        before = snapshot(fixtures)
        with tempfile.TemporaryFile(dir=td) as data:
            data.write(json.dumps({"base": td, "cases": inputs, "disk": True}).encode())
            data.seek(0)
            expected = subprocess.check_output(guard([], ["node", "--no-global-search-paths", "-e", ORACLE]),
                                               cwd=npm, env=env, stdin=data, timeout=100)
        if before != snapshot(fixtures):
            raise AssertionError("Arborist changed disk inputs")
        values = json.dumps(list(map(json.dumps, inputs))).encode()
        actual = subprocess.check_output(guard([], [binary, "idealDisk"]), cwd=npm, env=env, input=values, timeout=100)
        if before != snapshot(fixtures):
            raise AssertionError("vnpm changed disk inputs")
        return list(zip(cases, json.loads(expected), json.loads(actual), strict=True))


def check_disk(npm, env, binary):
    for group in [installed, locked, disabled, legacy, workspaces, selected, local, global_requests]:
        cases = list(group())
        divergences = 0
        # Serialize the global fixture's filesystem work for deterministic insertion of children.
        case_env = dict(env, UV_THREADPOOL_SIZE="1") if group is global_requests else env
        for d, want, got in collect_disk(npm, case_env, binary, cases):
            if d.get("repair"):
                divergences += 1
                check_legacy_edge(d, want, got)
            elif d.get("observeCycle"):
                divergences += 1
                if want != [["EOBSERVEDCYCLE", "400 placements, last 100 alternate", None, None], [], None]:
                    raise AssertionError((d, want))
                if got != [["ERESOLVELIMIT", "Resolution step limit exceeded", None, None], [], None]:
                    raise AssertionError((d, got))
            elif d.get("invalidLink"):
                divergences += 1
                spec = d["pkg"]["dependencies"]["local"]
                if want[:2] != [None, []] or want[2][""][9] != [
                        ["prod", "local", spec, spec, "node_modules/local", "INVALID", False]]:
                    raise AssertionError((d, want))
                if want[2]["node_modules/local"][3] != "local":
                    raise AssertionError((d, want))
                if got != [["EINVALIDTREE", "Unresolved dependency local from ", None, None], [], None]:
                    raise AssertionError((d, got))
            elif not json_equal(want, got):
                raise AssertionError((d, want, got))
        print(f"Ideal {group.__name__}: {len(cases)-divergences} read-only Arborist inputs match,"
              f" {divergences} divergent outcomes checked separately.")
