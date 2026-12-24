"""Local saves of package.json and shrinkwrap metadata in reify.js."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json

from check_cli import worker_count
from check_ls import files
from check_reify import install
from offline_pair import pair


GROUPS = ("dependencies", "devDependencies", "peerDependencies", "optionalDependencies")
ASCII = ("Z", "a-", "a_", "A", "a", "z")
INTERNATIONAL = (("na", "é", "e\u0301", "z"), ("z", "中", "😀", "ß", "ss", "m"),
                 ("x", "Ｘ", "K", "K", "k", "가", "가", "가A"))


def dependencies(group, names):
    rows = {"": {"name": "app", "version": "1.0.0"}, "x": {"name": "x", "version": "1.0.0"}}
    deps = {}
    for i, name in enumerate(names):
        d = "dep" + str(i)
        rows[d] = {"name": d, "version": "1.0.0"}
        deps[name] = "file:" + d
    rows[""][group] = deps
    return files(rows)


INVALID = b"EINVALIDPACKAGENAME"
MISSING = b"Cannot read properties of undefined (reading 'spec')"


def explicit_adds():
    # reify.js updateNodes reads edge.spec before checking edge.to.
    for names in ((), ("x",), ("x", "z"), INTERNATIONAL[-1]):
        data = dependencies("peerDependencies", names)
        for flags in ("", "--save-peer", "--save-prod", "--no-save", "--save-dev", "--dry-run",
                      "--package-lock-only", "--save-optional"):
            case = install("install ./x --offline --legacy-peer-deps --no-package-lock " + flags, data)
            fails = flags == "--save-peer" or ("x" in names and flags in ("", "--package-lock-only"))
            yield case, MISSING if fails else None


def manifests():
    # Ordinary installable names, including case and punctuation ties.
    for group, order, cmd in product(GROUPS, (ASCII, ASCII[::-1]),
                                     ("rm missing", "install ./x", "rm a --package-lock-only")):
        yield install(cmd + " --offline", dependencies(group, order)), None

    for names in INTERNATIONAL:
        for order, cmd in product((names, names[::-1]), ("rm missing", "install ./x")):
            # Skipping peer resolution leaves these declarations on the
            # manifest without constructing invalid registry requests.
            data = dependencies("peerDependencies", order)
            case = install(cmd + " --legacy-peer-deps --offline --no-package-lock", data)
            yield case, MISSING if cmd == "install ./x" and "x" in order else None
            if cmd == "install ./x" and "x" in order:
                extra = files({"fresh": {"name": "fresh", "version": "1.0.0"}})
                yield install("install ./fresh --legacy-peer-deps --offline --no-package-lock",
                              {**data, **extra}), None
        for group, cmd in product(GROUPS, ("install ./x", "install ./x --package-lock-only")):
            yield install(cmd + " --offline", dependencies(group, names)), INVALID
    yield from explicit_adds()


def check_saves(npm, binary, isolated_env, title, cases):
    def compare(job):
        i, (case, error) = job
        status = int(error is not None)
        a, b = pair(npm, binary, isolated_env, case, i)
        if a != b or a[0] != status:
            raise AssertionError((title, i, case, status, a, b))
        path = "project/package.json"
        if error and error not in a[2]:
            raise AssertionError((i, case, a))
        if error or "--no-save" in case.args or "--dry-run" in case.args:
            if a[3][path][-1] != case.files[path].encode():
                raise AssertionError(("unexpected write", i, case, a))
        elif "install ./" in case.args:
            target = case.args.split("./", 1)[1].split()[0]
            saved = json.loads(a[3][path][-1])
            if not any(saved.get(group, {}).get(target) == "file:" + target for group in GROUPS):
                raise AssertionError(("missing local declaration", i, case, a))
        return status

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        results = list(pool.map(compare, enumerate(cases)))
    print(f"{title}: {len(results)} CLI matches, {results.count(1)} errors.")


def check_manifest_order(npm, binary, isolated_env):
    check_saves(npm, binary, isolated_env, "Manifest order", manifests())


def lockfiles():
    # Keep ignored declarations in the root lock record, including
    # the original combination of conflicting package-lock options.
    for names in INTERNATIONAL:
        for order, cmd in product((names, names[::-1]), (
            "rm missing", "install ./fresh", "install ./fresh --package-lock-only",
            "install ./fresh --package-lock-only --no-package-lock --omit=dev --omit=optional",
            "install ./fresh --no-format-package-lock", "install ./fresh --lockfile-version=2",
        )):
            extra = files({"fresh": {"name": "fresh", "version": "1.2.3"}})
            data = {**dependencies("peerDependencies", order), **extra}
            yield install(cmd + " --legacy-peer-deps --offline", data), None
    original = dependencies("peerDependencies", INTERNATIONAL[0])
    yield install("install ./x --package-lock-only --offline --no-package-lock "
                  "--legacy-peer-deps --omit=dev --omit=optional", original), None
    # Package names are ASCII. Locations may have Unicode characters.
    for dirs in (("z", "é", "e\u0301", "ab"), ("z", "中", "😀", "ö"),
                 ("foo", "Foo", "x-y", "x_y"), ("β", "x", "가", "é")):
        for order in (dirs, dirs[::-1]):
            rows = {"": {"name": "app", "version": "1.0.0", "workspaces": ["members/*"]}}
            for i, path in enumerate(order):
                rows["members/" + path] = {"name": "local-" + str(i), "version": "1.0.0"}
            for cmd in ("install", "install --package-lock-only", "install --install-strategy=linked",
                        "install --lockfile-version=2", "install --no-format-package-lock",
                        "install --no-save", "install --omit-lockfile-registry-resolved"):
                yield install(cmd + " --offline", files(rows)), None


def check_lock_order(npm, binary, isolated_env):
    check_saves(npm, binary, isolated_env, "Lockfile order", lockfiles())
