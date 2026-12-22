"""Git lifecycle probes use synthetic repositories, controlled shell scripts and sealed-off networking."""

from concurrent.futures import ThreadPoolExecutor
from contextlib import nullcontext
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time

from check_cli import snapshot, worker_count
from check_git_remote import endpoint, execute, sessions
from check_install_cli import TIME, checked_time
from check_git_source import assert_cleanup_boundary
from git_fixture import serve
from reference import BIN


def repository(repo, env, pkg, files):
    repo.mkdir()
    settings = {**env, "GIT_CONFIG_NOSYSTEM": "1", "GIT_ALLOW_PROTOCOL": "file"}
    for who in ("AUTHOR", "COMMITTER"):
        settings.update({f"GIT_{who}_NAME": "Test", f"GIT_{who}_EMAIL": "test@localhost",
                         f"GIT_{who}_DATE": "2024-04-02T10:01:02+0000"})

    def git(*args):
        return subprocess.check_output(["/usr/bin/git", *args], cwd=repo, env=settings,
                                       stderr=subprocess.PIPE, timeout=10).decode().strip()

    git("init", "-b", "main")
    for name, contents in {"package.json": json.dumps({"name": "p", "version": "1.0.0", **pkg}), **files}.items():
        path = repo / name
        path.parent.mkdir(exist_ok=True, parents=True)
        path.write_text(contents)
    git("add", ".")
    git("commit", "-m", "prepare")
    return git("rev-parse", "HEAD")


ACTION = ('printf "%s|%s|%s|%s|%s|%s\\n" "$npm_lifecycle_event" "$npm_command" '
          '"$npm_config_ignore_scripts" "$npm_config_global" "$npm_config_force" '
          '"$npm_package_integrity" >> "$HOME/actions" && echo "$npm_lifecycle_event" >> events')
ALL = "preinstall install postinstall preprepare prepare postprepare prepack postpack".split()
PREPARE = {"prepare": ACTION}
GRANT = {"URL": True}


def sample(cmd, scripts=PREPARE, *, extra=None, files=None, grants=GRANT, config=None, protocol="file", code=0):
    return cmd, {"scripts": scripts, **(extra or {})}, files or {}, grants, config or {}, protocol, code


def cases():
    for cmd in ("pack URL", "pack URL --dry-run", "i URL --no-progress", "diff --diff=URL --diff=."):
        for scripts in (PREPARE, {h: ACTION for h in ALL}, {"prepack": ACTION, "build": ACTION},
                        {"postprepare": ACTION}, {"prepare": ACTION + " && printf done > generated.js"},
                        {"prepare": ACTION + " && echo generated > readme.md && echo events > .npmignore"}):
            for flags in (" --json", " --foreground-scripts", " --ignore-scripts --json"):
                yield sample(cmd + flags, scripts)
        yield sample(cmd, grants={"URL#SHA": True})
        yield sample(cmd, grants=None, config={"_PACOTE_NO_PREPARE_": "URL#SHA"}, code="blocked")
        yield sample(cmd, config={"_PACOTE_NO_PREPARE_": "URL#SHA"})
        yield sample(cmd + " --dangerously-allow-all-scripts --json", grants=None)
        yield sample(cmd + " --silent", {"prepare": ACTION + " && echo visible && echo diagnostic >&2"})
        yield sample(cmd, {"prepare": ACTION + " && test -f node_modules/helper/index.js"},
                     extra={"devDependencies": {"helper": "file:helper"}},
                     files={"helper/package.json": '{"name":"helper","version":"1.0.0"}', "helper/index.js": "ok"})
        if not cmd.startswith("i "):
            yield sample(cmd + " --allow-scripts=URL", grants=None)
    for cmd in ("pack URL --json", "i URL --json --no-progress", "diff --diff=URL --diff=."):
        for protocol in ("git", "http", "https"):
            yield sample(cmd, protocol=protocol)
            yield sample(cmd + " --ignore-scripts", protocol=protocol)
        for flags in ("", " --loglevel=error", " --silent"):
            yield sample(cmd + flags, {"prepare": "echo out; echo fail >&2; exit 7"}, code=7)
        yield sample(cmd, {"prepare": ACTION}, grants=None, code="blocked")
        yield sample(cmd, {"prepare": ACTION}, grants={"URL": False}, code="blocked")
        yield sample(cmd, {"prepare": ACTION}, grants={"p": True}, code="blocked")
        yield sample(cmd, {"prepare": ACTION}, grants={"URL#" + "a"*40: True}, code="blocked")
        if not cmd.startswith("i "):
            yield sample(cmd + " --allow-scripts=URL", grants={"URL": False}, code="blocked")

    # A range, a path targeting another package, or an unknown key used
    # to reduce to a repository-wide or SHA-only permission.
    for cmd in ("pack URL --json", "diff --diff=URL --diff=."):
        for key in ("#semver:*", "#path:other", "#anything:value", "#SHA::path:other",
                    "#SHA::unknown:key", "#path:../bad", "#path:"):
            yield sample(cmd, grants={"URL" + key: True}, code="blocked")
        for grant in ("URL#SHA::path:sub", "URL#path:sub"):
            files = {"sub/package.json": json.dumps({"name": "inner", "version": "1.0.0", "scripts": PREPARE})}
            yield sample(cmd.replace("URL", "URL#SHA::path:sub"), files=files, grants={grant: True})
        for grant in ("URL", "URL#SHA", "URL#path:other", "URL#SHA::path:sub:extra"):
            files = {"sub/package.json": json.dumps({"name": "inner", "version": "1.0.0", "scripts": PREPARE})}
            yield sample(cmd.replace("URL", "URL#SHA::path:sub"), files=files, grants={grant: True}, code="blocked")


def command_args(env, base, server, url, sha, cmd, grants, config):
    tool = base / "tools"
    tool.mkdir()
    # Any fallback to an unrelated npm on PATH must leave observable evidence.
    (tool / "npm").write_text("#!/bin/sh\necho forbidden >> \"$HOME/forbidden\"\nexit 89\n")
    (tool / "npm").chmod(0o755)
    expand = lambda s: s.replace("URL", url).replace("SHA", sha)
    host = {"name": "here", "version": "1.0.0"}
    if grants is not None:
        host["allowScripts"] = grants
    settings = {"PATH": str(tool) + ":" + env["PATH"], "UV_THREADPOOL_SIZE": "1",
                "npm_config_offline": "true" if server is None else "false",
                **{k: expand(v) for k, v in config.items()}}
    return expand(cmd) + " --allow-git=all", settings, {"project/package.json": expand(json.dumps(host))}


def describe(a, b):
    different = [k for k in sorted(a[3].keys() | b[3].keys()) if a[3].get(k) != b[3].get(k)]
    return [(i, x[:650] if isinstance(x, bytes) else x, y[:650] if isinstance(y, bytes) else y)
            for i, (x, y) in enumerate(zip(a[:3], b[:3])) if x != y], different[:8]


def run_pair(npm, env, binary, isolated_env, item):
    i, (cmd, pkg, files, grants, config, protocol, code) = item
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        base = Path(tmp)
        repo = base / "source"
        root = base / "fixture"
        key = f"prep-{i}"
        sha = repository(repo, env, pkg, files)
        before = snapshot(repo)
        with (nullcontext((None, None)) if protocol == "file" else serve(base, protocol)) as (server, cert):
            url = "git+" + repo.as_uri() if server is None else endpoint(server, protocol) + "source"
            command, opts, tree = command_args(env, base, server, url, sha, cmd, grants, config)
            def run(lean, drain, control=False):
                name = key + ("-control" if control else "-drained" if drain else "")
                test = command + (" --ignore-scripts" if control else "")
                start = time.monotonic_ns()
                result, requests = execute(npm, binary, isolated_env, server, cert, protocol, root,
                                           name, test, lean, opts, tree, drain)
                elapsed = (time.monotonic_ns() - start) // 1_000_000
                node = Path(shutil.which("node", path=env["PATH"])).resolve()
                program = str(binary) if lean else f"{node} {npm / 'bin/npm-cli.js'}"
                result = normalize(name, "vnpm" if lean else "npm", root, program, lean, elapsed, result)
                if "home/forbidden" in result[3] or snapshot(repo) != before:
                    raise AssertionError("Git preparation ran an unrelated npm or modified source")
                return result, sessions(protocol, requests)

            raw = run(False, False)
            a, left = run(False, True)
            b, right = run(True, False)
            control = run(False, True, True) if code == 'blocked' else None
            return key, code, a, b, raw, left, right, control, cmd.startswith("i ")


def normalize(key, label, root, program, lean, elapsed, result):
    code, out, err, files = result
    raw = BIN.parent / "git-source-raw" / f"{key}-{label}"
    (raw / "stdout").write_bytes(out)
    (raw / "stderr").write_bytes(err)
    if TIME.search(out):
        out = checked_time(out, elapsed, raw / "timed")
    if code == 7:
        # Check actual executable names first. The JS implementation reports
        # node plus its CLI module, the native one reports its executable.
        tag = (program + " install --force ").encode()
        stage = str(root / "cache/_cacache/tmp/git-clone").encode()
        token = re.escape(stage) + (rb"[a-f0-9]{32}" if lean else rb"[A-Za-z0-9]{6}")
        paths = set(re.findall(token + rb"(?=\\n|\n|$)", out + b"\n" + err))
        if len(paths) > 1:
            raise AssertionError(("inconsistent preparation directory", paths))
        def stream(value):
            if value and value.count(tag) != 1:
                raise AssertionError((key, tag, value))
            for path in paths:
                value = value.replace(path, stage + b"<unique>")
            return value.replace(tag, b"<installer> install --force ")
        out, err = stream(out), stream(err)
    return (code, out, err, files)


def compare(key, code, a, b, raw, left, right, control, installing):
    original, original_order = raw
    if left != right or original_order != left:
        raise AssertionError((key, original_order, left, right))
    if a[0] == 0:
        # The direct execution and the extra event-loop drain must agree
        # on all streams and every path outside of the original clone.
        residue = assert_cleanup_boundary(key, original, a)
    else:
        residue = 0
        if original != a:
            raise AssertionError((key, "drain", describe(original, a)))
    if code == "blocked":
        clean, requests = control
        # --ignore-scripts disables npm's install-scripts warnings as well
        # as execution. Preserve the exact warning from the original install.
        if installing:
            if clean[2] or a[:3] != b[:3]:
                raise AssertionError((key, "warning", a[:3], b[:3], clean[2]))
            if a[1] != clean[1]:
                # The JSON equivalent of the warning is a complete unreviewedScripts array.
                # Build it independently from the known installation and literal fixture.
                doc = json.loads(clean[1])
                doc["unreviewedScripts"] = [{**doc["add"][0], "scripts": PREPARE}]
                if (json.dumps(doc, indent=2) + "\n").encode() != a[1]:
                    raise AssertionError((key, "unreviewedScripts", a[1], clean[1]))
            expected = (clean[0], a[1], a[2], clean[3])
        else:
            expected = clean
        if (a[0] or b[0] or left != requests or b != expected or
                "home/actions" in b[3] or "home/actions" not in a[3]):
            raise AssertionError((key, "denied", describe(clean, b)))
        return None
    if a != b or a[0] != code:
        raise AssertionError((key, code, a[0], b[0], describe(a, b)))
    return residue


def check_git_prepare(npm, env, binary, isolated_env):
    samples = list(cases())
    def verify(item):
        return compare(*run_pair(npm, env, binary, isolated_env, item))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        results = list(pool.map(verify, enumerate(samples)))
    residues = [n for n in results if n is not None and n > 0]
    print(f"Git preparation: {results.count(0)} direct matches, {len(residues)} with temporary files, "
          f"{results.count(None)} independent authorization controls. Residual counts: {residues}")
