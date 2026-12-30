"""File and HTTP observations for dedupe.js, find-dupes.js and uninstall.js."""

from dataclasses import replace
import gzip
import json
from pathlib import Path
import shutil
import tempfile

from check_archive import package_bytes
from check_audit_bulk import BULK
from check_cli import Case
from check_completion import candidate
from check_install_cli import checked_time
from check_ls import files
from mock_registry import Registry, Reply, compare_results, run_cli
from reference import BIN, check_temp_root, reference_command
from test_ports import guard

SUB = "test-sub"
ARCHIVE = "/test-sub/-/test-sub-1.0.0.tgz"
PARENTS = {"test-dep-a": "1.0.1", "test-dep-b": "1.0.0"}


def removal_cases():
    # uninstall.js #2 has a lock but no root manifest. Removing only b
    # drops both a and b, even though the old lock still declares a.
    dep = {"version": "1.0.0"}
    root = {"name": "test-rm-single-lib", **dep, "dependencies": {"a": "*"}}
    lock = {"name": root["name"], **dep, "lockfileVersion": 2, "requires": True,
            "packages": {"": root, "node_modules/a": dep, "node_modules/b": dep},
            "dependencies": {"a": dep, "b": dep}}
    data = files({"node_modules/" + name: {"name": name, **dep} for name in ("a", "b")})
    data["project/package-lock.json"] = json.dumps(lock)
    yield "remove", Case(["uninstall", "b"], files=data)
    # #8: mock-npm creates an empty global modules directory by default.
    # A failed global readdir drops all candidates, including the locals.
    local = ("project/node_modules/foo", "project/node_modules/bar")
    complete = candidate(["npm", "uninstall", ""])
    yield "complete", replace(complete, dirs=(*local, "prefix/lib/node_modules"))
    yield "no-global-dir", replace(complete, dirs=local)


def duplicate_case(variant):
    root = {"name": "test-top", "version": "1.0.0", "dependencies": dict.fromkeys(PARENTS, "*")}
    tree = {"": root}
    args = ["find-dupes", "--no-dry-run"] if variant == "preview" else ["dedupe"]
    args.append("--maxsockets=1")
    links = {}
    parents = PARENTS.copy()
    if variant == "multi":
        parents["test-dep-c"] = "1.0.2"
        root["dependencies"]["test-dep-c"] = "*"
    for name, version in parents.items():
        where = "node_modules/" + name
        child = "2" if name == "test-dep-c" else "1"
        tree[where] = {"name": name, "version": version,
                       "dependencies": {SUB: child if variant == "multi" else "*"}}
        tree[where + "/node_modules/" + SUB] = {"name": SUB, "version": child + ".0.0"}
    if variant in ("retired", "optional", "workspace"):
        tree["node_modules/filter"] = {"name": "filter", "version": "9.0.0"}
    if variant == "optional":
        root["optionalDependencies"] = {"filter": "9.0.0"}
        args.append("--omit=optional")
    elif variant == "workspace":
        root["workspaces"] = ["packages/*"]
        tree["packages/member"] = {"name": "member", "version": "1.0.0", "dependencies": root["dependencies"]}
        links["project/node_modules/member"] = "../packages/member"
        root["dependencies"] = {"filter": "9.0.0"}
        args.append("--workspace=member")
    elif variant == "no-audit":
        args.append("--no-audit")
    data = files(tree)
    if variant in ("depth", "breadth"):
        packages = tree if variant == "depth" else dict(sorted(tree.items(), key=lambda pair: pair[0].count("/")))
        data["project/package-lock.json"] = json.dumps({
            "name": root["name"], "version": root["version"], "lockfileVersion": 3,
            "requires": True, "packages": packages})
    return Case(args, files=data, links=links, env={"UV_THREADPOOL_SIZE": "1"})


def routes(variant):
    def route(base, method, path, headers, body):
        if method == "POST" and path == BULK:
            return Reply({})
        if method == "GET" and not body:
            if path == ARCHIVE:
                return Reply(package_bytes({"name": SUB, "version": "1.0.0"}))
            if path == "/" + SUB:
                numbers = ["1.0.0", "2.0.0"] if variant == "multi" else ["1.0.0"]
                versions = {v: {"name": SUB, "version": v,
                                "dist": {"tarball": base + ARCHIVE[1:].replace("1.0.0", v)}} for v in numbers}
                return Reply({"name": SUB, "dist-tags": {"latest": numbers[-1]}, "versions": versions},
                             content_length=False)
        raise AssertionError((variant, method, path, body))

    return route


def check_duplicates(variant, observation):
    _, out, _, tree, requests = observation
    preview = variant == "preview"
    audit = variant not in ("preview", "no-audit")
    expected = [("GET", "/" + SUB)] * (2 if variant == "multi" else 1)
    if audit:
        expected.append(("POST", BULK))
    if not preview:
        expected.append(("GET", ARCHIVE))
    if [(r[0], r[1]) for r in requests] != expected:
        raise AssertionError((variant, requests))
    if audit:
        # Arborist audit-report.js traverses the packageName index, whose
        # order survives hoisting. Only current, in-scope versions belong.
        before = {"test-dep-a": ["1.0.1"], SUB: ["1.0.0"], "test-dep-b": ["1.0.0"]}
        if variant == "breadth":
            before = {"test-dep-a": ["1.0.1"], "test-dep-b": ["1.0.0"], SUB: ["1.0.0"]}
        if variant == "multi":
            before[SUB] = ["2.0.0", "1.0.0"]
            before["test-dep-c"] = ["1.0.2"]
        _, _, headers, body = requests[-2]
        if headers["content-encoding"] != "gzip" or gzip.decompress(body) != json.dumps(
                before, separators=(",", ":")).encode():
            raise AssertionError((variant, headers, body, before))
    if variant in ("preview", "no-audit") and b"added 1 package, and removed 2 packages in " not in out:
        raise AssertionError((variant, out))
    if ("project/node_modules/" + SUB in tree) == preview:
        raise AssertionError((variant, "incorrect hoisted package"))
    for parent in PARENTS:
        old = "project/node_modules/" + parent + "/node_modules/" + SUB
        if (old in tree) != preview:
            raise AssertionError((variant, old))
    if not preview:
        pkg = json.loads(tree["project/node_modules/test-sub/package.json"][2])
        if pkg != {"name": SUB, "version": "1.0.0"}:
            raise AssertionError((variant, pkg))


def validate(variant, result):
    code, out, err, tree, requests = result
    if code or err:
        raise AssertionError((variant, code, out, err))
    if variant == "remove":
        if (requests or b"removed 2 packages in " not in out
                or any("project/node_modules/" + name in tree for name in ("a", "b"))):
            raise AssertionError((variant, out, requests))
    elif variant in ("complete", "no-global-dir"):
        if requests or out != (b"bar\nfoo\n" if variant == "complete" else b""):
            raise AssertionError((variant, out, requests))
    else:
        check_duplicates(variant, result)


def named_updates(npm, binary, isolated_env):
    # build-ideal-tree.js #queueNamedUpdates visits the sources of the
    # *installed* duplicates. They belong to a workspace hidden by a link.
    from check_registry_cli import pair
    original = duplicate_case("workspace")
    target = "node_modules/" + SUB
    children = {"node_modules/" + name + "/" + target for name in PARENTS}
    checked = 0
    for cmd in (["dedupe"], ["update", SUB], ["find-dupes"], ["update", "other"]):
        for opt in ("", "--dry-run", "--package-lock-only", "--install-strategy=nested",
                    "--install-strategy=shallow", "--workspaces", "--include-workspace-root",
                    "--no-package-lock"):
            args = [*cmd, "--maxsockets=1", "--no-audit", "--json", "--no-fund"]
            if opt != "--workspaces":
                args.append("--workspace=member")
            if opt:
                args.append(opt)
            case = replace(original, args=args)
            label = f"member-{checked}"
            results = pair("install_registry", (label, (case, routes("workspace"))), npm, binary, isolated_env)
            compare_results(f"{label} {args}", *results)
            code, out, err, tree, requests = results[0]
            preview = cmd[0] == "find-dupes" or opt == "--dry-run"
            selected = cmd[-1] != "other"
            hoist = selected and not opt.startswith("--install-strategy=")
            plan = hoist and opt != "--package-lock-only"
            applied = plan and not preview
            summary = json.loads(out)
            if code or err or (summary["added"], summary["removed"]) != ((1, 2) if plan else (0, 0)):
                raise AssertionError((args, code, out, err))
            paths = ["/" + SUB] if selected else []
            if applied:
                paths.append(ARCHIVE)
            if [(r[0], r[1]) for r in requests] != [("GET", path) for path in paths]:
                raise AssertionError((args, requests))
            slots = children | {target}
            installed = {s for s in slots if "project/" + s + "/package.json" in tree}
            if installed != ({target} if applied else children):
                raise AssertionError((args, installed))
            for name in ("package-lock.json", "node_modules/.package-lock.json"):
                lock = tree.get("project/" + name)
                written = not preview and (name != "package-lock.json" or opt != "--no-package-lock")
                if (lock is not None) != written:
                    raise AssertionError((args, name, written))
                if written:
                    locked = slots.intersection(json.loads(lock[2])["packages"])
                    if locked != ({target} if hoist else children):
                        raise AssertionError((args, name, locked))
            checked += 1
    print(f"Workspace dedupe, find-dupes and update: {checked} CLI pairs match.")


def check_tree_mutations(npm, binary, isolated_env):
    variants = ["preview", "no-audit", "default", "depth", "breadth", "multi", "optional", "retired", "workspace"]
    examples = [*removal_cases(), *((v, duplicate_case(v)) for v in variants)]
    parent = check_temp_root(npm.parent)
    raw = Path(tempfile.mkdtemp(prefix="tree-mutations-", dir=BIN.parent))
    for variant, case in examples:
        results = []
        with Registry(routes(variant), accept_order=True) as server, tempfile.TemporaryDirectory(dir=parent) as tmp:
            root = Path(tmp) / "fixture"
            for label, cmd in [("npm", reference_command(npm, case.args)), ("vnpm", [binary])]:
                obs = run_cli(server, root, case, guard([server.server.server_port], cmd), isolated_env)
                validate(variant, obs.result())
                if case.args[0] != "completion":
                    obs.stdout = checked_time(obs.stdout, obs.end - obs.start, raw / f"{variant}-{label}.stdout")
                results.append(obs.result())
                shutil.rmtree(root)
        compare_results("tree mutation " + variant, *results)
    print(f"Uninstall, dedupe and find-dupes: {len(examples)} CLI pairs match (raw in {raw}).")
    named_updates(npm, binary, isolated_env)
