"""Cached lifecycle options in CLI commands that call a library.
Every script only appends the current package/event to a fixture-owned file.
"""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import replace
from itertools import product

from check_cli import Case, worker_count
from check_dependency_scripts import ALLOW, DENY, TRACE, dcase
from check_ls import files
from check_pack import pair as pack_pair
from check_prepare import MARK
from check_rebuild_scripts import fixture, pkg, root
from check_reify import pair


def install(cmd, grant, value, source, events, key="ignore-scripts"):
    project = {"project/.npmrc": f"{key}={value if source == 'project' else '0'}\n"}
    data = project if source != "env" else {}
    if cmd.startswith("rebuild"):
        policy = {} if grant is None else {"p": grant}
        case = fixture("--json " + cmd[7:], {
            "": root(policy, dependencies={"p": "*"}), "node_modules/p": pkg("p"),
        }, extra=data)
    else:
        policy = None if grant is None else ALLOW if grant else DENY
        # Record a prepare outside the packed tree for exact comparison of the
        # retained denial, independently of the archive and install contents.
        directory = cmd == "i --install-links"
        child = pkg("p")
        if directory and not grant:
            child["scripts"]["prepare"] = MARK
        case = dcase(cmd, policy, locked=cmd in ("ci", "cit"), link=directory, p=child,
                     r={"scripts": dict.fromkeys(events, TRACE)}, data=data)
    if source == "env":
        return replace(case, env={**case.env, "npm_config_" + key.replace("-", "_"): value})
    if source == "cli":
        return replace(case, args=case.args + " --" + key + "=" + value)
    return case


def commands():
    # lib/commands/{install,ci,rebuild}.js and arborist/lib/arborist/{rebuild,reify}.js.
    events = ("preinstall", "install", "postinstall", "dependencies")
    for value, source, cmd, grant in product(("0", "0.0", "false", "true", "null", "-1e-324"),
                                              ("project", "env"), ("i", "ci", "up", "prune", "dedupe", "rebuild"),
                                              (True, False)):
        yield install(cmd, grant, value, source, events), False
    events += ("predependencies", "postdependencies", "pretest", "test", "posttest")
    modes = ("i", "ci", "it", "cit", "i --install-strategy=linked", "i --strict-allow-scripts", "i --no-bin-links",
             "i --install-links", "i --foreground-scripts", "rm missing", "up", "prune", "dedupe", "rebuild",
             "rebuild --strict-allow-scripts")
    for value, source, cmd, grant in product(("0.0", "false", "true"), ("project", "cli"), modes, (None, True, False)):
        refused = cmd == "i --install-links" and not grant and value == "false"
        yield install(cmd, grant, value, source, events), refused


def other_commands(key="ignore-scripts"):
    events = ("preversion", "version", "postversion", "pretest", "test", "posttest", "prepack", "prepare",
              "postpack", "preshow", "show", "postshow")
    app = {"name": "app", "version": "1.0.0", "scripts": dict.fromkeys(events, TRACE)}
    modes = ("version patch --no-git-tag-version --json", "pack --json", "pack --dry-run --json",
             "diff --diff=./sub --diff=. --json", "run show --json", "test --json")
    for value, source, cmd in product(("0", "-1e-324", "false", "true", "null"), ("user", "env", "cli"), modes):
        data = files({"": app, "sub": dict(app, name="child")})
        env = {"UV_THREADPOOL_SIZE": "1"}
        if source == "user":
            data["home/.npmrc"] = f"{key}={value}\n"
        elif source == "env":
            env["npm_config_" + key.replace("-", "_")] = value
        else:
            cmd += " --" + key + "=" + value
        yield Case(cmd, files=data, env=env)


def review_cases():
    # lib/utils/strict-allow-scripts-preflight.js and the Arborist rebuild
    # stages both read flatOptions before the first dependency hook.
    events = ("preinstall", "dependencies", "postinstall", "test")
    modes = ("i", "ci", "up", "prune", "dedupe", "rebuild", "rm missing",
             "i --install-strategy=linked", "i --no-bin-links", "it", "cit")
    for key, cmd, grant, source, value in product(("strict-allow-scripts", "foreground-scripts"),
                                                 modes, (None, True, False), ("project", "env"),
                                                 ("0.0", "false")):
        case = install(cmd, grant, value, source, events, key)
        refused = key == "strict-allow-scripts" and grant is None and value == "0.0"
        yield case, refused
    for cmd, source, flag in product(("i", "ci", "up", "prune", "dedupe", "rebuild"), ("project", "env"),
                                     ("--no-strict-allow-scripts", "--ignore-scripts")):
        case = install(cmd, None, "-1e-324", source, events, "strict-allow-scripts")
        yield replace(case, args=case.args + " " + flag), False
    for cmd, source in product(("i", "ci", "prune", "rebuild"), ("project", "env")):
        case = install(cmd, True, "0", source, events, "foreground-scripts")
        yield replace(case, args=case.args + " --no-foreground-scripts"), False


def other_error(case):
    # nopt consumes only literal true/false for a Boolean-only CLI option.
    # Unlike config-file numbers, 0 and null remain positional arguments.
    # version accepts one positional; pack treats the extra word as a package.
    name = case.args.split()[0]
    if case.args.endswith(("--foreground-scripts=0", "--foreground-scripts=null")):
        return {"version": "EUSAGE", "pack": "ENOTCACHED"}.get(name)
    # The leading hyphen starts a separate unknown option; version accepts it.
    if case.args.endswith("--foreground-scripts=-1e-324") and name != "version":
        return "EUNKNOWNCONFIG"
    return None


def check_script_review(npm, binary, isolated_env):
    steps = list(review_cases())
    others = list(other_commands("foreground-scripts"))

    def compare(item):
        i, (case, refused) = item
        run = pair if i < len(steps) else pack_pair
        a, b = run(npm, binary, isolated_env, case, f"flat-review-{i}")
        error = "ESTRICTALLOWSCRIPTS" if refused else other_error(case)
        if a != b or a[0] != int(error is not None) or (error and error.encode() not in a[1] + a[2]):
            raise AssertionError(("script review and output", i, case, a, b))

    denied = sum(refused for case, refused in steps)
    option_errors = sum(other_error(case) is not None for case in others)
    if (len(steps), len(others), denied, option_errors) != (296, 90, 22, 11):
        raise AssertionError("incomplete review/foreground matrix")
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(steps + [(case, False) for case in others])))
    print(f"Script review and output: {len(steps)} installs/rebuilds including {denied} strict rejections, "
          f"{len(others)} commands including {option_errors} CLI errors match.")


def check_script_options(npm, binary, isolated_env):
    steps = list(commands())
    others = list(other_commands())

    def compare(item):
        i, (case, refused) = item
        run = pair if i < len(steps) else pack_pair
        a, b = run(npm, binary, isolated_env, case, f"flat-ignore-{i}")
        if not refused:
            if a != b:
                raise AssertionError(("cached ignore-scripts", i, case, a, b))
            return
        # Keep the existing check_prepare.py policy boundary for unapproved directories.
        marker = "project/seen"
        if (a[0] or a[:3] != b[:3] or marker in b[3] or
                a[3] != b[3] | {marker: ("file", 0o644, b"prepare\n")}):
            raise AssertionError(("directory prepare denial", i, case, a, b))

    denied = sum(refused for case, refused in steps)
    if (len(steps), len(others), denied) != (414, 90, 4):
        raise AssertionError("incomplete script option matrix")
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(steps + [(case, False) for case in others])))
    print(f"Cached script options: {len(steps)-denied} installs/rebuilds and {len(others)} commands match, "
          f"{denied} prepare refusals verified.")
