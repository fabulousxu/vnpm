"""Link and rebuild fixtures from the pinned test/lib/commands suites."""

import json
import posixpath
import subprocess

from check_cli import Case, snapshot
from check_ls import files
from offline_pair import pair
from reference import REVISION, SOURCE, check_temp_root

NM = "project/node_modules/"
LIB = "prefix/lib/node_modules/"
SUCCESS = b"rebuilt dependencies successfully\n"


def pkg(name, version="1.0.0", **extra):
    return dict(name=name, version=version, **extra)


def link_case(number):
    root = pkg("my-project")
    data = {"other/scoped-linked/package.json": json.dumps(pkg("@myscope/linked"))}
    if number == 7:
        real = "other/real-global-prefix"
        links = {"alias": "./" + real, real + "/lib/node_modules/@myscope/linked": "../../../../scoped-linked"}
        return Case(["link", "@myscope/linked", "--json"], files=data | files({"": root}),
                    env={"npm_config_prefix": "{BASE}/alias"}, links=links)
    args = ["link", "test-pkg-link", "@myscope/linked", "@myscope/bar", "a", "file:../other/link-me-too", "--json"]
    for name in ("@myscope/foo", "@myscope/bar", "a", "b"):
        data[LIB + name + "/package.json"] = json.dumps(pkg(name))
    for name in ("test-pkg-link", "link-me-too"):
        data[f"other/{name}/package.json"] = json.dumps(pkg(name))
    links = {LIB + "@myscope/linked": "../../../../other/scoped-linked",
             LIB + "test-pkg-link": "../../../other/test-pkg-link"}
    packages = {"": root, "node_modules/foo": pkg("foo")}
    dependencies = {"foo": "^1.0.0"}
    if number == 4:
        root["workspaces"] = ["packages/*"]
        packages["packages/x"] = pkg("x", dependencies=dependencies)
        args.append("--workspace=x")
    else:
        root["dependencies"] = dependencies
    return Case(args, files=data | files(packages), links=links)


def record(name):
    return f"node -e \"require('fs').writeFileSync('{name}', '')\""


def rebuild_case(number, approved=False, bundled=True):
    args = ["rebuild"]
    if number == 1:
        packages = {"node_modules/" + n: pkg(n, bin="cwd", scripts={"preinstall": record("cwd")})
                    for n in ("a", "b")}
        if approved:
            packages[""] = pkg("host", dependencies={"a": "1.0.0", "b": "1.0.0"},
                               allowScripts={"a": True, "b": True})
        return Case(args, files=files(packages))
    if number == 3:
        packages = {name: pkg(name.split("/")[-1], version, bin="index.js") for name, version in [
            ("node_modules/a", "1.0.0"), ("node_modules/b", "1.0.0"), ("node_modules/a/node_modules/b", "2.0.0")]}
        return Case([*args, "b@2"], files=files(packages) | {f"project/{k}/index.js": "" for k in packages})
    if number in (6, 12):
        manifest = pkg("a", bin="index.js") if number == 6 else pkg("canvas", scripts={"install": "echo install"})
        base = LIB + manifest["name"]
        return Case([*args, "--global"], files={base + "/package.json": json.dumps(manifest), base + "/index.js": ""})
    if number in (10, 11):
        canvas = pkg("canvas", scripts={"install": record("ran")})
        return Case([*args, "--strict-allow-scripts", *(["canvas"] if number == 11 else [])],
                    files=files({"": pkg("host"), "node_modules/canvas": canvas}))
    if number == 15:
        root = pkg("host", dependencies={"parent": "1.0.0"})
        if approved:
            root["allowScripts"] = {"bcrypt": True}
        parent = pkg("parent", dependencies={"bcrypt": "1.0.0"})
        if bundled:
            parent["bundleDependencies"] = ["bcrypt"]
        child = pkg("bcrypt", bin="index.js", scripts={"install": record("ran")})
        data = files({"": root, "node_modules/parent": parent, "node_modules/parent/node_modules/bcrypt": child})
        data[NM + "parent/index.js"] = data[NM + "parent/node_modules/bcrypt/index.js"] = ""
        return Case([*args, "bcrypt"], files=data)
    raise ValueError(number)


def link_snapshot(number, tree):
    # printLinks sorts by pkgid. For these ASCII fixture names that is the
    # lexical order of local link names. Map all three fixture roots exactly.
    def anchor(path):
        for actual, mock in (("project/", "prefix/"), ("prefix/lib/", "global/"), ("other/", "other/")):
            if path.startswith(actual):
                return "{CWD}/" + mock + path[len(actual):]
        raise AssertionError(("unexpected link target", path))

    rows = []
    for key, entry in sorted(tree.items()):
        if key.startswith(NM) and entry[0] == "link":
            target = posixpath.normpath(posixpath.join(posixpath.dirname(key), entry[1]))
            if json.loads(tree[target + "/package.json"][2])["name"] != key.removeprefix(NM):
                raise AssertionError((key, target))
            rows.append(f"{anchor(key)} -> {anchor(target)}\n")
    name = {3: "link global linked pkg to local nm when using args",
            4: "link global linked pkg to local workspace using args",
            7: "link pkg already in global space when prefix is a symlink"}[number]
    path = "tap-snapshots/test/lib/commands/link.js.test.cjs"
    raw = subprocess.check_output(
        ["git", "--no-optional-locks", "--no-replace-objects", "-C", SOURCE,
         "cat-file", "blob", f"{REVISION}:{path}"],
        env={"GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": ""})
    _, rest = raw.split(f"exports[`test/lib/commands/link.js TAP {name} > ".encode())
    _, body = rest.split(b"] = `\n", 1)
    expected = body.split(b"`", 1)[0]
    if ("".join(rows) + "\n").encode() != expected:
        raise AssertionError((number, rows, expected))


def before_rebuild(cwd):
    for name in ("a", "b"):
        for suffix in (f"{name}/cwd", f".bin/{name}"):
            path = cwd / "node_modules" / suffix
            if path.exists() or path.is_symlink():
                raise AssertionError(("unexpected preexisting build file", path))
    for path in ("canvas/ran", "parent/node_modules/bcrypt/ran", "a/node_modules/.bin/b"):
        if (cwd / "node_modules" / path).exists():
            raise AssertionError(("unexpected preexisting build file", path))


def check_rebuilt(number, approved, bundled, result):
    code, out, err, state = result
    if number in (10, 11):
        ok = (code == 1 and not out and b"ESTRICTALLOWSCRIPTS" in err
              and b"canvas@1.0.0" in err and NM + "canvas/ran" not in state)
    elif code or out != SUCCESS:
        ok = False
    elif number == 1:
        # The original t.ok receives callbacks without executing statSync.
        # Inspect actual files: by default the two undeclared scripts are
        # blocked. With a declared, approved pair each must create its bin.
        ok = (not err if approved else b"2 packages had install scripts blocked" in err)
        for name in ("a", "b"):
            body, link = state.get(NM + name + "/cwd"), state.get(NM + ".bin/" + name)
            if approved:
                ok = ok and body == ("file", 0o755, b"") and link == ("link", f"../{name}/cwd")
            else:
                ok = ok and body is None and link is None
    elif number == 3:
        ok = (not err and NM + ".bin/b" not in state
              and state[NM + "a/node_modules/.bin/b"] == ("link", "../b/index.js"))
    elif number == 6:
        # As above, the callback is not invoked. The actual POSIX global
        # bin is under prefix/bin, one level above lib.
        ok = (not err and state["prefix/bin/a"] == ("link", "../lib/node_modules/a/index.js")
              and state[LIB + "a/index.js"][1] == 0o755 and LIB + ".bin/a" not in state)
    elif number == 12:
        ok = (b"install scripts blocked because they are not covered by allowScripts" in err
              and b"npm config set allow-scripts=canvas" in err and b"approve-scripts" not in err)
    elif number == 15:
        nested = NM + "parent/node_modules/"
        ran = state.get(nested + "bcrypt/ran")
        linked = state.get(nested + ".bin/bcrypt")
        if bundled:
            ok = not err and ran is None and linked is None
        else:
            ok = not err and ran[2] == b"" and linked == ("link", "../bcrypt/index.js")
    else:
        raise ValueError(number)
    if not ok:
        raise AssertionError((number, approved, bundled, result))


def check_strict_owners(npm, binary, isolated_env):
    # link.js linkPkg resolves every owner before constructing the global
    # Arborist. A bad prefix must not even create its lib directory.
    inputs = [
        ("missing", {}, {}, "ENOENT", 2),
        ("file/subdir", {"project/file": "keep"}, {}, "ENOTDIR", 20),
        ("loop", {}, {"project/loop": "loop"}, "ELOOP", 40),
        ("x" * 257, {}, {}, "ENAMETOOLONG", 36),
        ("alias", {}, {"project/alias": "unavailable"}, "ENOENT", 2),
    ]
    formats = ([], ["--json"], ["--silent"], ["--json", "--silent"])
    for index, (path, data, links, code, errno) in enumerate(inputs):
        for flags in formats:
            case = Case(["link", "--strict-allow-scripts", "--no-audit", "--no-fund",
                         "--prefix", path, *flags], files=data, links=links)
            initial = []
            a, b = pair(npm, binary, isolated_env, case, f"link-owner-{index}",
                        stdin=subprocess.DEVNULL, setup=lambda cwd: initial.append(snapshot(cwd.parent)))
            if a != b or a[0] != 256 - errno or initial != [a[3], b[3]]:
                raise AssertionError((path, flags, a, b, initial))
            if "--json" in flags and json.loads(a[1])["error"]["code"] != code:
                raise AssertionError((path, flags, a[:3]))
            if "--silent" not in flags and b"npm error syscall realpath\n" not in a[2]:
                raise AssertionError((path, flags, a[:3]))
    print(f"Strict link: {len(inputs) * len(formats)} realpath failures match with no tree changes.")


def check_tree_links(npm, binary, isolated_env):
    check_temp_root(npm.parent)
    for number in (3, 4, 7):
        case = link_case(number)
        a, b = pair(npm, binary, isolated_env, case, f"link-{number}", stdin=subprocess.DEVNULL)
        if a != b or a[0] or a[2] or a[3]["project/package.json"][2] != case.files["project/package.json"].encode():
            raise AssertionError((number, a, b))
        link_snapshot(number, a[3])
        if number != 7 and a[3][LIB + "link-me-too"] != ("link", "../../../other/link-me-too"):
            raise AssertionError((number, "missing first-stage global link"))
    cases = [(n, False, True) for n in (1, 3, 6, 10, 11, 12, 15)]
    cases.extend([(1, True, True), (15, True, True), (15, True, False)])
    for number, approved, bundled in cases:
        case = rebuild_case(number, approved, bundled)
        a, b = pair(npm, binary, isolated_env, case, f"rebuild-{number}",
                    stdin=subprocess.DEVNULL, setup=before_rebuild)
        if a != b:
            raise AssertionError((number, approved, bundled, a, b))
        check_rebuilt(number, approved, bundled, a)
    print("Link and rebuild: 3 original link snapshots and 10 rebuild comparisons match.")
    check_strict_owners(npm, binary, isolated_env)
