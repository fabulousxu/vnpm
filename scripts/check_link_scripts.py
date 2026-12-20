"""lib/commands/link.js (test/lib/commands/link.js) and its two-stage
script policy. Global prefixes and all executable code are local fixtures."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json

from check_cli import Case, worker_count
from check_ls import files
from check_reify import pair
from check_registry_cli import pair as registry_pair

from check_rebuild_scripts import pkg, TRACE, META
from check_link import LIB, LIBDIR
from check_install_registry import package, route


VERBOSE = META + '; echo "global=$npm_config_global prefix=$npm_config_prefix" >> meta'
LOCAL = {"file:p": True}
BOTH = {"file:p": True, "file:../../project/p": True}
EXTERNAL = {"file:../prefix/lib/node_modules/p": True}
POLICIES = [None, LOCAL, BOTH, EXTERNAL, {"p":True}, {"file:p":False}, {"file:{BASE}/project/p":True}]
FLAGS = ["", " --foreground-scripts", " --ignore-scripts", " --strict-allow-scripts", " --dangerously-allow-all-scripts",
         " --dry-run", " --save", " --strict-allow-scripts --ignore-scripts"]


def lcase(cmd, policy=None, *, style="path", script=TRACE, extra=None, env=None, dirs=LIBDIR, app=None):
    root = {"name":"app","version":"1.0.0"}
    if policy is not None:
        root["allowScripts"] = policy
    links = {}
    child = pkg("p", script)
    if style == "owner":
        root.update(pkg("app", script))
        data = {}
    elif style == "empty":
        data = {}
    elif style == "global":
        data = {LIB+"p/package.json":json.dumps(child)}
    elif style == "outside":
        data = {"other/package.json":json.dumps(child)}
        links = {LIB+"p":"../../../other"}
    else:
        data = files({"p":child})
        if style == "already":
            links = {LIB+"p":"../../../project/p"}
        elif style == "workspace":
            root["workspaces"] = ["p"]
    data.update(files({"":{**root,**(app or {})}}))
    data.update(extra or {})
    return Case(cmd+" --no-audit --json", files=data, env={"UV_THREADPOOL_SIZE":"1",**(env or {})}, dirs=dirs, links=links)


# Only the late local strict failure creates the empty parent upstream.
LATE = {"project/node_modules": ("dir",)}


def cases():
    for cmd, style in [("link", "owner"), ("link .", "owner"), ("link -w p", "workspace"), ("link p", "global"),
                       ("link p", "outside"), ("link p", "already"), ("link ./p", "path")]:
        for flags, policy in product(FLAGS, POLICIES):
            late = False
            if flags == " --strict-allow-scripts":
                if style == "global":
                    late = policy != EXTERNAL
                elif style == "outside":
                    late = True
                elif style == "already":
                    late = policy is None or policy in [EXTERNAL, {"p":True}]
            yield lcase(cmd+flags, policy, style=style), LATE if late else {}
        for flags, policy in product(["", " --foreground-scripts", " --dangerously-allow-all-scripts"], [None, BOTH]):
            yield lcase(cmd+flags, policy, style=style, script=VERBOSE), {}


def extra():
    for policy,cmd in product([None, {"file:p":True}, {"bad@^1":True}],
                              ["link", "link ./p","link p", "link -w p"]):
        style = {"link":"owner", "link ./p":"path","link p":"already","link -w p":"workspace"}[cmd]
        for flags in ["", " --strict-allow-scripts", " --dangerously-allow-all-scripts",
                      " --ignore-scripts", " --strict-allow-scripts --ignore-scripts"]:
            for val in ["file:p", "file:../../project", "bad@^2"]:
                late = (style == "already" and flags == " --strict-allow-scripts"
                        and policy != LOCAL and val != "file:p")
                case = lcase(cmd+flags, policy, style=style, extra={"project/.npmrc":"allow-scripts="+val+"\n"})
                yield case, LATE if late else {}
            yield lcase(cmd+flags+" --allow-scripts=file:p", policy, style=style), {}
            yield lcase(cmd+flags, policy, style=style, env={"npm_config_allow_scripts":"p"}), {}


def failures():
    for cmd, style in [("link", "owner"), ("link -w p", "workspace"), ("link p","global"),
                       ("link p","already"), ("link ./p","path")]:
        for flags in ["", " --foreground-scripts", " --ignore-scripts", " --dangerously-allow-all-scripts",
                      " --dangerously-allow-all-scripts --foreground-scripts"]:
            for policy in [None, BOTH, LOCAL]:
                delta = {}
                # The package remains linked after the first failing hook
                # in npm. With only LOCAL the global stage succeeds, so the
                # rollback must be restricted to the new local link.
                if "ignore-scripts" not in flags:
                    all_allowed = "dangerously-allow-all-scripts" in flags
                    if style == "owner" and all_allowed:
                        delta = {LIB[:-1]: ("dir",), LIB+"app": ("link", "../../../project")}
                    elif ((style == "workspace" and all_allowed) or
                          (style == "path" and (all_allowed or policy == BOTH))):
                        delta = {LIB[:-1]: ("dir",), LIB+"p": ("link", "../../../project/p")}
                    elif style == "global" and all_allowed:
                        delta = {**LATE, "project/node_modules/p": ("link", "../../prefix/lib/node_modules/p")}
                    elif style in ["already","path"] and (all_allowed or policy is not None):
                        delta = {**LATE, "project/node_modules/p": ("link", "../p")}
                yield lcase(cmd+flags, policy, style=style,
                            script=TRACE+'; echo error; echo err >&2; exit 13'), delta
    for flags, policy in product(["", " --foreground-scripts", " --ignore-scripts", " --strict-allow-scripts"],
                                  [None, BOTH, LOCAL]):
        for event in ["predependencies", "dependencies", "postdependencies"]:
            yield lcase("link ./p"+flags, policy, app={"scripts":{event: TRACE+'; echo error; exit 12'}}), {}


def registry_cases():
    for flags, policy in product(FLAGS + [" --strict-allow-scripts --foreground-scripts"],
                                 [None, {"p":True}, {"p":False}, {"p@1.0.0": True}, EXTERNAL,
                                  {"p":True, **EXTERNAL}]):
        for command in ["link p","link p@1"]:
            child = package(scripts={"install": TRACE,"postinstall": VERBOSE, "prepare": TRACE})
            late = "--strict-allow-scripts" in flags and "--ignore-scripts" not in flags and policy in [{"p":True}, {"p":False}, {"p@1.0.0":True}]
            yield (lcase(command+flags, policy, style="empty"), route(child)), LATE if late else {}


def frozen():
    for first, next_value in product([True, False], [True, False]):
        policy = {"file:../../project/p": True, "file:p": first}
        app = {"name": "app", "version": "1.0.0", "allowScripts": {"file:p": next_value}}
        change = (TRACE+'; if test "$npm_lifecycle_event" = preinstall && ! test -e changed; then '
                  "echo '"+json.dumps(app)+"' > \"$INIT_CWD/package.json\"; touch changed; fi")
        for flags in ["", " --foreground-scripts", " --strict-allow-scripts", " --ignore-scripts"]:
            expected = 0 if "--ignore-scripts" in flags else 8 if first else 4
            yield lcase("link ./p"+flags, policy, script=change), expected


def compare(title, a, b, delta):
    if not delta:
        if a != b:
            raise AssertionError((title, a, b))
        return
    # Check the two outcomes independently and compare everything else,
    # including captured bytes, modes, cache rows and registry requests.
    if (a[:3] != b[:3] or a[4:] != b[4:] or delta.keys() & b[3].keys() or
            a[3] != {**b[3], **delta} or any(".vnpm-" in k for k in b[3])):
        raise AssertionError((title, a, b, delta))
    if delta == LATE:
        if b[0] != 1 or b"ESTRICTALLOWSCRIPTS" not in b[2]:
            raise AssertionError(("unexpected refusal", title, b))
    else:
        logs = [v[2] for k, v in b[3].items() if k.endswith("/calls")]
        name = "app" if LIB+"app" in delta else "p"
        if b[0] != 13 or logs != [f"{name}:preinstall\n".encode()]:
            raise AssertionError(("unverified hook failure", title, b))


def check_link_scripts(npm, binary, isolated_env):
    local = [*cases(), *extra(), *failures()]
    registry = list(registry_cases())

    def offline(item):
        i, (c, delta) = item
        a, b = pair(npm, binary, isolated_env, c, f"link-scripts-{i}")
        compare(("local link scripts", i, c.args), a, b, delta)

    def online(item):
        i, ((c, serve), delta) = item
        a, b = registry_pair("link_scripts", (i, (c, serve)), npm, binary, isolated_env)
        compare(("registry link scripts", i, c.args), a, b, delta)

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(offline, enumerate(local)))
        list(pool.map(online, enumerate(registry)))
    mutations = list(frozen())
    for i, (c, expected) in enumerate(mutations):
        a, b = pair(npm, binary, isolated_env, c, f"link-policy-{i}")
        compare(("frozen policy", i, c.args), a, b, {})
        marker = b[3].get("project/p/calls", ("", 0, b""))[2]
        if b[0] or len(marker.splitlines()) != expected:
            raise AssertionError(("project reread the changed policy", c.args, expected, b))
    print(f"Link policy snapshot: {len(mutations)} cases match.")
    for title, data in [("offline", local), ("registry", registry)]:
        differences = sum(bool(delta) for _, delta in data)
        print(f"Link lifecycle {title}: {len(data)-differences} cases match, {differences} rollback differences checked.")
