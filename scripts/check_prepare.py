"""pacote/lib/dir.js and libnpmdiff/lib/tarball.js, including scripts
in source directories and the exact cache entries produced by packing."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from check_dependency_scripts import dcase, ALLOW, DENY, TRACE, META, pkg
from check_ls import files
from check_cli import Case, worker_count
from check_reify import pair


def source(cmd="i", policy=ALLOW, **kw):
    return dcase(cmd+" --install-links", policy, link=True, add="./p" in cmd, **kw)


def changes():
    rewrite = {"name": "p", "version": "1.0.0", "files": ["calls", "patches"],
               "patchedDependencies": {"x": "./patches/x.patch"}}
    manifest = json.dumps(rewrite, indent=2)
    variants = [
        TRACE+"; mkdir generated; echo from-prepare > generated/out.js",
        TRACE+"; echo 'calls' > .npmignore",
        TRACE+"; printf '%s\\n' '"+manifest+"' > package.json",
        TRACE+"; sed -i 's/1\\.0\\.0/2.3.4/g' package.json",
        TRACE+"; echo generated > readme.md",
        TRACE+"; chmod 755 calls",
    ]
    for cmd,body in product(["i", "i ./p", "i --foreground-scripts", "i --install-strategy=linked",
                             "i --strict-allow-scripts", "up"], variants):
        yield source(cmd, scripts={"prepare": body, "prepack": "exit 74", "postpack": "exit 75"},
                     extra={"patches/x.patch": "never ship", "patches/good": "yes", "spare": "file"})


def failing():
    for kind, cmd, body in product(["dependencies", "optionalDependencies"],
            ["i", "i --foreground-scripts", "i --strict-allow-scripts", "i --install-strategy=linked",
             "i --install-strategy=linked --foreground-scripts", "i ./p", "up", "i --silent", "i --loglevel=error"],
            ["echo out; echo err >&2; exit 7", "kill -PIPE $$", "kill -TERM $$"]):
        if "./p" in cmd and kind == "optionalDependencies":
            cmd += " -O"
        yield source(cmd, dependency=kind, scripts={"prepare":TRACE+"; "+body})
    for flag in ["", " --foreground-scripts"]:
        for kind in ["dependencies", "optionalDependencies"]:
            yield source("i --script-shell=/no-such-vnpm-shell"+flag, dependency=kind)


def comparisons():
    q = {"project/q/package.json": '{"name":"q","version":"2.0.0"}', "project/q/calls": "two"}
    for policy, user, cmd in product([None, ALLOW],
              ["./p", "file:p", "p@file:p", "./node_modules/p"],
              ["", " --foreground-scripts", " --ignore-scripts", " --dry-run", " --diff-name-only",
               " --silent", " --allow-directory=none", " --allow-directory=root"]):
        target = "node_modules/p" if user.startswith("./node_modules") else "p"
        tree = files({"": {"name":"app", "version":"1.0.0","allowScripts":policy},
                      target: pkg("p",META)}) | q
        yield Case(f"diff --diff={user} --diff=./q --json"+cmd, files=tree, env={"UV_THREADPOOL_SIZE":"1"})
    for flags in ["", " --foreground-scripts", " --silent", " --ignore-scripts"]:
        for body in [TRACE+"; echo out; echo err >&2; exit 7","kill -TERM $$","kill -PIPE $$"]:
            yield dcase("diff --diff=./q --diff=./p"+flags,ALLOW,link=True,scripts={"prepare":body},data=q)


def bundled(cmd,policy=ALLOW,body=TRACE):
    return source(cmd,policy,p=pkg("p",body,events=["prepare"],bundleDependencies=["b"],dependencies={"b":"1"}),
                  data=files({"p/node_modules/b":pkg("b")}))


def bundles():
    for flags, layout, body in product([" --dry-run", " --package-lock-only", "", " --ignore-scripts",
                  " --foreground-scripts", " --strict-allow-scripts", " --allow-directory=none"],
                 [""," --install-strategy=linked"],[TRACE, META, "echo source > calls; exit 6"]):
        yield bundled("i"+flags+layout,body=body)


def approved():
    for command, body, flags in product(["i", "i ./p", "up", "prune", "dedupe"],
               [TRACE, META],
               ["", " --foreground-scripts", " --install-strategy=linked", " --install-strategy=nested",
                " --strict-allow-scripts", " --dangerously-allow-all-scripts", " --script-shell=/bin/bash",
                " --no-save"," --no-package-lock", " --silent", " --foreground-scripts --color=always"]):
        yield source(command+flags,p=pkg("p",body))
    for flags, policy in product(
            [" --dry-run"," --ignore-scripts"," --ignore-scripts --dangerously-allow-all-scripts",
             " --ignore-scripts --strict-allow-scripts"," --allow-directory=none",
             " --package-lock-only"," --strict-allow-scripts"," --dangerously-allow-all-scripts"],
            [None,ALLOW,DENY,{"p":True}]):
        if policy == DENY and flags == " --strict-allow-scripts":
            continue  # verified with the refusal cases
        yield source("i"+flags,policy)
    for policy in [{"file:./p": True},{"./p": True},{"file:{BASE}/project/p": True}]:
        yield source("i",policy)
    for cmd in ["i","i ./p","i --foreground-scripts","i --strict-allow-scripts"]:
        yield source(cmd,None,data={"project/.npmrc":"allow-scripts=file:p\n"})
        yield source(cmd,ALLOW,scripts={"preprepare":"exit 78","postprepare":"exit 79","install":TRACE})
        yield source(cmd,ALLOW,scripts={"prepare":"echo made > calls","install":"test -s calls && "+TRACE})


MARK = 'echo "$npm_lifecycle_event" >> "$INIT_CWD/seen"'


def refusals():
    # Keep the marker outside the input directory. This lets both versions
    # produce byte-identical archives, lockfiles, diagnostics and cache rows.
    policies = [DENY, None, {"p":True}, {"file:p": True, "./p": False},
                {"file:p.tgz":True}, {"file:./q":True}, {"file:p":"true"}]
    for cmd, policy in product(["i", "i ./p", "up", "i --install-strategy=linked", "i --silent",
                                "i --install-strategy=nested", "prune"], policies):
        yield source(cmd,policy,scripts={"prepare":MARK})
    for flags, policy in product([" --dry-run"," --package-lock-only",""],[None,DENY]):
        yield bundled("i"+flags,policy,MARK)
    yield source("i --strict-allow-scripts", DENY,scripts={"prepare":MARK})
    yield source("i", DENY,data={"project/.npmrc":"allow-scripts=file:p\n"},scripts={"prepare":MARK})
    for cmd in ["diff --diff=./p --diff=./q", "diff --diff=./q --diff=./p", "diff --diff=p --diff=./q"]:
        yield dcase(cmd, DENY, link=True, scripts={"prepare":MARK}, links={"project/node_modules/p":"../p"},
                    data=files({"q":{"name":"q","version":"1.0.0"}}))
    yield dcase("diff --diff=p --diff=./q", None, link=True, scripts={"prepare":MARK},
                links={"project/node_modules/p":"../p"}, data=files({"q":{"name":"q","version":"1.0.0"}}))


def repeated():
    for cmd, policy in product(["ci","ci --ignore-scripts","ci --strict-allow-scripts",
                              "ci --install-strategy=linked","ci --foreground-scripts",
                              "ci --dry-run","ci --package-lock-only","i","up","dedupe"],
                              [ALLOW,{"./p":True}]):
        c = source(cmd, policy, p=pkg("p", META), locked=True, data={"project/node_modules/old/x":"old"})
        lock = "project/package-lock.json"
        tree = json.loads(c.files[lock])
        tree["packages"]["node_modules/p"] = dict(tree["packages"].pop("p"),resolved="file:p")
        c.files[lock] = json.dumps(tree)
        yield c
    for cmd in ["i --ignore-scripts","i --dangerously-allow-all-scripts","i --strict-allow-scripts","i --foreground-scripts"]:
        root = {"name":"app", "version":"1.0.0", "dependencies":{"alt":"file:../other"},
                "allowScripts":{"file:../other":True}}
        source_files = files({"":root}) | {"other/package.json":json.dumps(pkg("p",META))}
        yield Case(cmd+" --install-links --no-audit --json", files=source_files)


def both_sides():
    for flags in ["", " --ignore-scripts", " --diff-name-only", " --silent", " --color=always"]:
        def script(peer):
            return ('echo ready > calls; n=0; while ! test -s ../'+peer+'/calls; do '
                    'n=$((n+1)); test "$n" -lt 150 || exit 77; sleep 0.02; done; '+META)
        tree = files({"":{"name":"app","version":"1.0.0"},
                      "p":pkg("p",script("q")), "q":pkg("q",script("p"))})
        yield Case("diff --diff=./p --diff=./q --json"+flags, files=tree)
    for flags in [" --allow-scripts=p", " --script-shell=/no-such-vnpm-shell", " --strict-allow-scripts",
                  " --foreground-scripts", " --ignore-scripts", " --dangerously-allow-all-scripts"]:
        for spec in ["--diff=p", "--diff=./p"]:
            yield dcase("diff "+spec+" --diff=./q"+flags,ALLOW,link=True,scripts={"prepare":META},
                        links={"project/node_modules/p":"../p"},data=files({"q":{"name":"q","version":"2.0.0"}}))


def cases():
    yield from approved()
    yield from changes()
    yield from bundles()
    yield from failing()
    yield from comparisons()
    yield from repeated()
    yield from both_sides()


def check_prepare(npm, binary, isolated_env):
    matches = list(cases())
    blocked = list(refusals())

    def compare(item):
        i, c = item
        a, b = pair(npm, binary, isolated_env, c, f"prepare-{i}")
        if i < len(matches):
            if a != b:
                raise AssertionError(("directory prepare", i, c, a, b))
            return
        marker = "project/seen"
        if (a[0] or a[:3] != b[:3] or marker in b[3] or
                a[3] != b[3] | {marker: ("file", 0o644, b"prepare\n")}):
            raise AssertionError(("unexpected directory prepare grant", i, c, a, b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(matches+blocked)))
    print(f"Directory prepare: {len(matches)} CLI cases match, {len(blocked)} policy differences verified.")
