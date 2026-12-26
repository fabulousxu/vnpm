"""Install-script review commands, matching test/lib/commands/{install,approve,deny}-scripts.js
and test/lib/utils/allow-scripts-{writer,prune}.js. Scripts are harmless canaries.
"""
from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
import os
import time

from check_cli import Case, worker_count
from check_completion import candidate
from check_ls import files
from offline_pair import pair


def pkg(name,version="1.0.0",events=("install",),**extra):
    return {"name":name,"version":version,"scripts":{ev:f"echo {ev}-{name} > forbidden" for ev in events},**extra}


def base(policy=None,*,lock=True,extra=None,rc=None):
    root = pkg("app",dependencies={"a":"1","alias":"npm:p@^1","z":"1","plain":"1"})
    if policy is not None:
        root["allowScripts"] = policy
    packages = {"":root,
                "node_modules/a":pkg("a",events=["postinstall","prepare","install","preinstall"],dependencies={"p":"2"}),
                "node_modules/alias":pkg("fake"),
                "node_modules/z":pkg("z",events=["postinstall"]),
                "node_modules/plain":pkg("plain",events=["prepare"]),
                "node_modules/a/node_modules/p":pkg("p","2.0.0")}
    data = files(packages)
    if extra:
        data.update(extra)
    if rc:
        data["project/.npmrc"]=rc
    if lock:
        records = {"":root}
        for location,node in packages.items():
            if not location:
                continue
            name = "p" if location.endswith("alias") else node["name"]
            version=node["version"]
            url = f"https://registry.invalid/{name}/-/{name}-{version}.tgz"
            records[location]={"version":version,"resolved":url,"name":name}
        data["project/package-lock.json"]=json.dumps({"lockfileVersion":3,"packages":records})
    return data


def case(cmd, files=None, **kw):
    # Match the single-worker inventory traversal. Keep all ordering checks
    # in stdout, diagnostics and package.json, including multi-package edits.
    return Case(cmd, files={} if files is None else files, env={"UV_THREADPOOL_SIZE": "1"}, **kw)


def cases():
    for cmd in ["install-scripts","install-scripts approve","install-scripts deny",
                "install-scripts list --all","install-scripts ls x","install-scripts nope",
                "install-scripts prune --all","install-scripts prune a","approve-scripts","deny-scripts",
                "approve-scripts --allow-scripts-pending x","approve-scripts --allow-scripts-pending --all",
                "deny-scripts --allow-scripts-pending","deny-scripts --allow-scripts-pending a",
                "install-scripts ls -g","install-scripts bad -g","deny-scripts -g","approve-scripts a -g",
                "install-scripts ls -w a","install-scripts ls --allow-scripts=p","approve-scripts a --allow-scripts=p"]:
        for mode in [""," --json"]:
            yield case(cmd+mode,base())
    for cmd,data in product(["install-scripts ls","install-scripts prune","approve-scripts --all","deny-scripts x"],
                            [{},{"project/package.json":"{"},{"project/package.json":"{}"}]):
        yield case(cmd,data)
        yield case(cmd+" --json",data)
    for policy,cmd in product([None,{},{"p":True,"a":False},{"p@1.0.0":True,"p@2.0.0":False,"z":"yes"},
                               {"a@next":True,"p@^1":False,"bad name@":True,"plain":True},
                               {"p@1.0.0 || 2.0.0":True,"fake":True,"alias":True},[True,False],"a"],
                              ["install-scripts ls","install-scripts list --json",
                               "approve-scripts --allow-scripts-pending","install-scripts ls --ignore-scripts",
                               "install-scripts ls --dangerously-allow-all-scripts --json",
                               "install-scripts ls --color=always","install-scripts ls --package-lock-only",
                               "install-scripts ls --silent","install-scripts ls --json --strict-allow-scripts",
                               "install-scripts ls --allow-scripts-pending"]):
        yield case(cmd,base(policy))
    for rc,policy in product(["allow-scripts[]=p\nallow-scripts[]=z\n","allow-scripts=plain,a,p\n",
                              "allow-scripts=plain@latest,p@1.x\n"],[None,{"p":False,"z":True}]):
        for cmd in ["install-scripts ls","approve-scripts --all --json","deny-scripts --all"]:
            yield case(cmd,base(policy,rc=rc))
    for lock,cmd in product([True,False],
                            ["install-scripts ls","approve-scripts p","install-scripts approve p@^1 a",
                             "install-scripts approve p@~2.0.0 -a","install-scripts approve p@latest",
                             "approve-scripts p@^3","approve-scripts alias","approve-scripts fake",
                             "approve-scripts p a a p@1","approve-scripts p@1 p@2",
                             "deny-scripts p@1","deny-scripts plain","deny-scripts x y p",
                             "install-scripts deny app","install-scripts deny a --dry-run",
                             "install-scripts approve p --dry-run","install-scripts approve --all",
                             "install-scripts deny --all","approve-scripts --all --no-allow-scripts-pin",
                             "approve-scripts --all --ignore-scripts","deny-scripts --all --dangerously-allow-all-scripts"]):
        for mode in [""," --json"]:
            yield case(cmd+mode,base(lock=lock))
    for policy,cmd in product([{"p":True},{"p":False},{"p@*":False},{"p@latest":False},
                               {"p@0.8.0":False,"p@1.0.0":True},{"p@1.0.0 || 3.0.0":False},
                               {"p@0.5.0":True,"a":True,"p@2.0.0":True,"p":True},{"p@1.0.0":True},
                               {"z":1,"p@1.0.0 || 2.0.0":True,"p@^2":True}],
                              ["approve-scripts p","approve-scripts p --json","approve-scripts p@1",
                               "approve-scripts p --no-allow-scripts-pin","deny-scripts p","deny-scripts p --json",
                               "install-scripts approve --all","install-scripts deny --all --json"]):
        yield case(cmd,base(policy))
    for policy,cmd in product([{},{"p":True},{"p@0.0.1":True},{"fake":False,"alias":True},
                               {"plain":True,"a":False,"x":True,"p@^1":False},
                               {"p@2.0.0":True,"p@1.0.0":False,"p@0.5.0":True},
                               {"p@1 || 2":False,"p@latest":True,"z":False,"bad name@":True},
                               {"x":None,"z":0,"other":"value","plain":False,"p":True}],
                              ["install-scripts prune","install-scripts prune --dry-run",
                               "install-scripts prune --json","install-scripts prune --dry-run --json",
                               "install-scripts prune --allow-scripts=x --ignore-scripts"]):
        yield case(cmd,base(policy))
    for flags in [{},{"gypfile":False},{"hasInstallScript":True}]:
        for events in [[],["prepare"],["install"],["preinstall"],["postinstall","prepare"]]:
            data = files({"":pkg("root",dependencies={"p":"*"}),"node_modules/p":pkg("p",events=events,**flags)})
            for binding in [False,True]:
                yield case("install-scripts ls",{**data,**({"project/node_modules/p/binding.gyp":"{}"} if binding else {})})
    for cmd in ["install-scripts ls","install-scripts ls --json","approve-scripts p","deny-scripts p",
                "approve-scripts --all","install-scripts deny --all --json","install-scripts prune"]:
        root = pkg("app",dependencies={"p":"file:./vendor/p"},allowScripts={"other":True})
        yield case(cmd,files({"":root,"vendor/p":pkg("p",events=["prepare","postinstall","install"])}),
                   links={"project/node_modules/p":"../vendor/p"})
        yield case(cmd,files({"":pkg("app",workspaces=["packages/*"]),"packages/p":pkg("p")}),
                   links={"project/node_modules/p":"../packages/p"})
        yield case(cmd,files({"":pkg("app",dependencies={"p":"*"},bundleDependencies=["p"]),
                              "node_modules/p":pkg("p")}))
        yield case(cmd,files({"":pkg("app"),"node_modules/p":pkg("p")}))
        for source in ["file:p.tgz","git+ssh://git@github.com/foo/bar.git#deadbeef",
                       "https://example.invalid/bundle.tgz"]:
            root=pkg("app",dependencies={"p":source})
            data=files({"":root,"node_modules/p":pkg("p",events=["prepare","install"])})
            records={"":root,"node_modules/p":{"version":"1.0.0","resolved":source}}
            data["project/package-lock.json"]=json.dumps({"lockfileVersion":3,"packages":records})
            yield case(cmd,data)
    # Hidden-lock order is distinct from the disk traversal. A marker with
    # no body must trigger readback, even if package-lock-only was requested.
    for cmd,marker,events in product(
            ["install-scripts ls","install-scripts ls --json","install-scripts ls --package-lock-only",
             "approve-scripts --all","deny-scripts --all --json","install-scripts prune"],
            [True,False],[[],["preinstall","postinstall"],["prepare"],["install"]]):
        root=pkg("root",dependencies={"a":"*","b":"*"},allowScripts={"unused":True})
        data=files({"":root,"node_modules/a":pkg("a",events=events),"node_modules/b":pkg("b")})
        records={f"node_modules/{name}":{"version":"1.0.0","hasInstallScript":marker,
                 "resolved":f"https://registry.invalid/{name}/-/{name}-1.0.0.tgz"} for name in ["b","a"]}
        data["project/node_modules/.package-lock.json"]=json.dumps({"lockfileVersion":3,"packages":records})
        yield case(cmd,data)
    yield from selection_cases()
    yield from pending_cases()
    yield from bundle_cases()
    yield from local_alias_cases()
    for subcommand in [[], ["approve"], ["deny"], ["ls"], ["prune"], ["frobnicate"]]:
        yield candidate(["npm", "install-scripts", *subcommand, ""])


def review_project(packages, policy=None, *, unresolved=(), bundled=()):
    """Build both disk manifests and logical lock entries, including nested slots."""
    root = {"name": "host", "version": "1.0.0",
            "dependencies": {slot: "*" for slot in packages if "/node_modules/" not in slot}}
    if policy is not None:
        root["allowScripts"] = policy
    records = {"": root}
    data = {"project/package.json": json.dumps(root, indent=2)}
    for slot, item in packages.items():
        path = "node_modules/" + slot
        data[f"project/{path}/package.json"] = json.dumps(item)
        record = {k: item[k] for k in ["version", "dependencies"] if k in item}
        if item.get("scripts"):
            record["hasInstallScript"] = True
        if slot in bundled:
            record["inBundle"] = True
        elif slot not in unresolved and "version" in item:
            name = item["name"]
            archive = f"{name.split('/')[-1]}-{item['version']}.tgz"
            record["resolved"] = f"https://registry.invalid/{name}/-/{archive}"
        records[path] = record
    data["project/package-lock.json"] = json.dumps({"lockfileVersion": 3, "requires": True, "packages": records})
    return data


def selection_cases():
    single = {"canvas": pkg("canvas")}
    dotted = "cordova.plugins.diagnostic"
    multiple = {"lodash": pkg("lodash", "4.17.21"),
                "top-of-tree": pkg("top-of-tree", events=[], dependencies={"lodash": "3.10.1"}),
                "top-of-tree/node_modules/lodash": pkg("lodash", "3.10.1")}
    for flags in ["", " --json"]:
        for args in ["canvas", "canvas --no-allow-scripts-pin", "canvas@9.9.9", "canvas not-installed",
                     "canvas@latest", "foo@@bar", "./local-pkg", "not-installed"]:
            yield case("approve-scripts " + args + flags, files=review_project(single))
        for cmd in ["install-scripts deny canvas", "install-scripts approve canvas --allow-scripts-pending",
                    "install-scripts approve not-installed", "install-scripts approve canvas -g",
                    "install-scripts prune -g", "deny-scripts canvas --allow-scripts-pin"]:
            yield case(cmd + flags, files=review_project(single))
        for cmd in ["approve-scripts " + dotted, "approve-scripts " + dotted + "@1.0.0",
                    "deny-scripts " + dotted + "@1.0.0"]:
            yield case(cmd + flags, files=review_project({dotted: pkg(dotted)}))
        yield case("approve-scripts @scope/pkg@2.0.0" + flags,
                   files=review_project({"@scope/pkg": pkg("@scope/pkg", "2.0.0")}))
        for args in ["lodash", "lodash@4.17.21", "lodash@^4", "lodash@latest", "--allow-scripts-pending"]:
            yield case("approve-scripts " + args + flags, files=review_project(multiple))
        for cmd in ["approve-scripts canvas", "approve-scripts --all"]:
            yield case(cmd + flags, files=review_project(single, unresolved=single))
        yield case("approve-scripts canvas" + flags, files=review_project(single, {"canvas@1.0.0": True}))


def pending_cases():
    pending = "approve-scripts --allow-scripts-pending"
    single = {"canvas": pkg("canvas")}
    for flags in ["", " --json"]:
        for cmd in [pending, pending + " --ignore-scripts", "approve-scripts --all"]:
            yield case(cmd + flags, files=review_project({**single, "sharp": pkg("sharp")}))
        for cmd in [pending, "approve-scripts --all", "deny-scripts --all"]:
            yield case(cmd + flags, files=review_project({}), dirs=("project/node_modules",))
            yield case(cmd + flags, files=review_project(single, {"canvas": True}))
        for policy in [None, {"canvas@^0.33.0": True}]:
            yield case(pending + flags, files=review_project(single, policy))
        yield case(pending + flags, files=review_project(single, {"canvas": True}, unresolved=single))
        # Real on-disk inputs for the unversioned node and synthetic install.
        unversioned = {"name": "no-version-pkg", "scripts": {"install": "echo install > forbidden"}}
        yield case(pending + flags, files=review_project({"no-version-pkg": unversioned}))
        native = review_project({"native-pkg": {"name": "native-pkg", "version": "1.0.0"}})
        native["project/node_modules/native-pkg/binding.gyp"] = "{}"
        yield case(pending + flags, files=native)


def bundle_cases():
    inner = "parent-pkg/node_modules/inner"
    for events in [[], ["install"]]:
        parent = pkg("parent-pkg", events=events, bundleDependencies=["inner"])
        data = review_project({"parent-pkg": parent, inner: pkg("inner")}, bundled=[inner])
        for cmd in ["approve-scripts --all", "approve-scripts inner"]:
            for flags in ["", " --json"]:
                yield case(cmd + flags, files=data)


def local_alias_cases():
    root = {"name": "host", "version": "1.0.0", "dependencies": {"foo": "file:./local-foo"}}
    data = files({"": root, "local-foo": pkg("local-foo")})
    records = {"": root, "node_modules/foo": {"resolved": "local-foo", "link": True},
               "local-foo": {"name": "local-foo", "version": "1.0.0", "hasInstallScript": True}}
    data["project/package-lock.json"] = json.dumps({"lockfileVersion": 3, "packages": records})
    for cmd in ["approve-scripts foo", "deny-scripts foo"]:
        yield case(cmd, files=data, links={"project/node_modules/foo": "../local-foo"})


STORE = ".store/canvas@1.0.0-c2FsdHNhbHRzYWx0c2FsdA"
STORE_TARGET = STORE + "/node_modules/canvas"


def linked_case(cmd, state, policy, *, resolved=True, root_lock=True):
    """Match setupLinkedProject in test/lib/commands/approve-scripts.js."""
    data = review_project({"canvas": pkg("canvas")}, policy, unresolved=[] if resolved else ["canvas"])
    source = "project/node_modules/canvas/package.json"
    data[f"project/node_modules/{STORE_TARGET}/package.json"] = data.pop(source)
    lock = json.loads(data["project/package-lock.json"])
    if state != "missing":
        hidden = {"node_modules/" + STORE: {}, "node_modules/" + STORE_TARGET: lock["packages"]["node_modules/canvas"],
                  "node_modules/canvas": {"resolved": "node_modules/" + STORE_TARGET, "link": True}}
        data["project/node_modules/.package-lock.json"] = json.dumps({"lockfileVersion": 3, "packages": hidden})
    if not root_lock:
        del data["project/package-lock.json"]
    return case(cmd, files=data, links={"project/node_modules/canvas": STORE_TARGET})


def stamp_hidden(state):
    def setup(cwd):
        hidden = cwd / "node_modules/.package-lock.json"
        if state == "missing":
            if hidden.exists():
                raise AssertionError(("unexpected hidden lock", hidden))
        elif state in ("fresh", "stale"):
            # Keep the trusted lock newer than every package directory.
            when = time.time() + 60 if state == "fresh" else 0
            os.utime(hidden, (when, when))
        else:
            raise ValueError(state)
    return setup


def linked_cases():
    pin = {"canvas@1.0.0": True}
    exception = {"canvas": True, "canvas@1.0.0": False}
    for cmd, state, policy, expected, resolved in [
        ("approve-scripts canvas", "fresh", None, pin, True),
        ("approve-scripts --all", "fresh", None, pin, True),
        ("approve-scripts --allow-scripts-pending", "fresh", pin, pin, True),
        ("deny-scripts canvas", "fresh", None, {"canvas": False}, True),
        ("approve-scripts canvas", "fresh", None, {"canvas": True}, False),
        ("approve-scripts canvas", "missing", None, {"canvas": True}, True),
        ("approve-scripts canvas", "stale", None, {"canvas": True}, True),
        ("install-scripts prune", "fresh", {**pin, "file:" + STORE_TARGET: True}, pin, True),
        ("install-scripts prune", "missing", exception, exception, True),
        ("install-scripts prune", "stale", exception, exception, True),
    ]:
        for flags in ["", " --json"]:
            options = " --install-strategy=linked" if state != "fresh" else ""
            root_lock = state != "fresh" or cmd != "install-scripts prune"
            sample = linked_case(cmd + options + flags, state, policy, resolved=resolved, root_lock=root_lock)
            yield sample, state, expected


def check_linked_review(npm, binary, isolated_env):
    samples = list(linked_cases())
    for i, (case, state, expected) in enumerate(samples):
        a, b = pair(npm, binary, isolated_env, case, i, setup=stamp_hidden(state))
        raw = a[3]["project/package.json"][2]
        if (a != b or a[0] != 0 or any(k.endswith("/forbidden") for k in a[3]) or
                json.loads(raw).get("allowScripts") != expected):
            raise AssertionError(("linked review", case.args, state, expected, a, b))
        if state != "fresh":
            if case.args.startswith("install-scripts prune") and raw != case.files["project/package.json"].encode():
                raise AssertionError(("prune changed an active denial", state, case.args, raw))
            if case.args.startswith("approve-scripts canvas") and b'no "resolved" URL' not in a[2]:
                raise AssertionError(("missing unpinned approval warning", state, case.args, a[2]))
    print(f"Linked script review: {len(samples)} CLI cases match, including retained denial exceptions.")


def prune_policy_cases():
    """test/lib/utils/allow-scripts-prune.js #1 and #3, through the CLI."""
    for dry in [False, True]:
        cmd = "install-scripts prune --json" + (" --dry-run" if dry else "")
        for value in [{}, None]:
            yield case(cmd, files({"": {"name": "project", "allowScripts": value}})), dry
        for name in ["pkg", "local"]:
            local = name == "local"
            resolved = ("file:{BASE}/project/local.tgz" if local else
                        "https://registry.npmjs.org/pkg/-/pkg-1.0.0.tgz")
            root = {"name": "project", "dependencies": {name: "file:local.tgz" if local else "*"}}
            if local:
                root["allowScripts"] = {resolved: True}
            slot = "node_modules/" + name
            data = files({"": root, slot: pkg(name)})
            lock = {slot: {"version": "1.0.0", "resolved": resolved, "hasInstallScript": True}}
            data["project/node_modules/.package-lock.json"] = json.dumps({"lockfileVersion": 3, "packages": lock})
            yield case(cmd, data), dry


def check_prune_policies(npm, binary, isolated_env):
    samples = list(prune_policy_cases())
    for i, (sample, dry) in enumerate(samples):
        manifests = []

        def prepare(cwd):
            manifests.append((cwd / "package.json").read_bytes())
            if "project/node_modules/.package-lock.json" in sample.files:
                stamp_hidden("fresh")(cwd)

        a, b = pair(npm, binary, isolated_env, sample, i, setup=prepare)
        expected = {"allowScripts": {"removed": [], "dryRun": dry}}
        if (a != b or a[0] != 0 or a[2] != b"" or json.loads(a[1]) != expected or
                manifests != [a[3]["project/package.json"][2], b[3]["project/package.json"][2]] or
                any(path.endswith("/forbidden") for path in a[3])):
            raise AssertionError(("prune policy", i, sample, a, b))
    print(f"Script policy pruning: {len(samples)} CLI cases match with unchanged manifests.")


def check_script_commands(npm,binary,isolated_env):
    local=list(cases())

    def compare(item):
        i,c=item
        a,b=pair(npm,binary,isolated_env,c,i)
        if a!=b or any(k.endswith("/forbidden") for k in a[3]):
            raise AssertionError((i,c,a,b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare,enumerate(local)))
    print(f"Script review: {len(local)} CLI cases match (streams, exit, manifest and installed files).")
    check_linked_review(npm, binary, isolated_env)
    check_prune_policies(npm, binary, isolated_env)
