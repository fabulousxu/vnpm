"""Prepare synthetic Git snapshots in a private namespace without any npm on PATH."""

import base64
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import io
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import time

from check_api_pack_git import payload, same
from check_cli import snapshot, worker_count
from check_fetch import normalize_cache
from check_git_prepare import ACTION, ALL, PREPARE, repository
from reference import BIN, ROOT, isolated_env

FULL = {event: ACTION for event in ALL}
SEEN = "git+file:///other\nURL#SHA"
GRANTED = {"allowScripts": {"URL": True}}
WRITE = {"dryRun": False, "cache": True}


def cases():
    for scripts in (PREPARE, FULL, {"build": ACTION}, {"postprepare": ACTION}, {"prepack": ACTION},
                    {"install": ACTION}, {"prepare": ACTION + " && printf content > generated.js"},
                    {"prepare": ACTION + " && echo hello && echo diagnostic >&2"}):
        for opts in ({}, WRITE, dict(WRITE, foregroundScripts=True), dict(WRITE, ignoreScripts=True),
                     {"preferOffline": True, "scriptShell": "/bin/sh"}, {"preferOnline": True}):
            yield {"scripts": scripts}, opts, GRANTED, "", "match", {}
    for scripts in (PREPARE, FULL, {"prepack": ACTION}):
        for opts in ({}, WRITE, {"foregroundScripts": True}):
            yield {"scripts": scripts}, opts, GRANTED, SEEN, "match", {}
    # npm test --ignore-scripts propagates a flag to the child installer.
    # The separate directory hook still reads the library options.
    for scripts in (PREPARE, FULL, {"prepack": ACTION}):
        for seen in ("", SEEN):
            yield {"scripts": scripts}, WRITE, GRANTED, seen, "inherited", {}
    for key in ("prepare", "install", "postinstall", "preprepare", "postprepare"):
        for opts in ({}, dict(WRITE, foregroundScripts=True)):
            scripts = dict(FULL, **{key: ACTION + " && echo out && echo err >&2 && exit 7"})
            yield {"scripts": scripts}, opts, GRANTED, "", "install", {}
            if key == "prepare":
                yield {"scripts": scripts}, opts, GRANTED, SEEN, "hook", {}
    for policy in ({"allowScripts": {"URL#SHA": True}}, {"dangerouslyAllowAllScripts": True}):
        yield {"scripts": PREPARE}, WRITE, policy, "", "match", {}
    for policy in ({}, {"allowScripts": {"URL": False}}, {"allowScripts": {"p": True}},
                   {"allowScripts": {"URL#SHA": False, "URL": True}}, {"allowScripts": {"URL#path:src": True}},
                   {"allowScripts": {"URL#semver:*": True}}, {"allowScripts": {"URL#bad:ref": True}},
                   {"allowScripts": {"URL": "true"}}, {"allowScripts": {"URL": 1}}, {"allowScripts": ["URL"]},
                   {"dangerouslyAllowAllScripts": "true"}, {"dangerouslyAllowAllScripts": 1}):
        for opts in ({}, WRITE):
            yield {"scripts": PREPARE, "allowScripts": {"p": True}}, opts, policy, "", "denied", {}
    for opts in ({}, WRITE):
        yield {"scripts": FULL}, opts, GRANTED, "x\n"*32, "EGIT", {}
        for custom in ({"npmBin": "npm"}, {"npmInstallCmd": ["help"]}, {"npmCliConfig": []}):
            yield {"scripts": PREPARE}, {**opts, **custom}, GRANTED, "", "ENOTSUP", {}
        yield {"workspaces": ["packages/*"], "scripts": PREPARE}, opts, GRANTED, "", "match", {}
        yield ({"scripts": {"prepare": ACTION + " && test -f node_modules/helper/index.js"},
                "devDependencies": {"helper": "file:helper"}}, opts, GRANTED, "", "match",
               {"helper/package.json": '{"name":"helper","version":"1.0.0"}', "helper/index.js": "ok"})


def failure(npm, env, cache, root, original, error):
    e = error["own"]
    prefix = str(cache / "tmp/git-clone")
    regex = re.compile(re.escape(prefix) + r"[A-Za-z0-9]{6}(?=\n|$)")
    if error["message"] == "git dep preparation failed":
        # Verify the full child identity on either side. Only the program
        # itself (JS module vs native executable) and mkdtemp suffix vary.
        if original:
            expected = str(Path(shutil.which("node", path=env["PATH"])).resolve())
            if e["args"].pop(0) != str(npm / "bin/npm-cli.js"):
                raise AssertionError(e)
        else:
            expected = str(BIN / "vnpm")
        if e["cmd"] != expected or e["args"][:2] != ["install", "--force"] or e["args"][-1] != "--global=false":
            raise AssertionError(e)
        e["cmd"] = "<installer>"
        paths = regex.findall(e["stderr"])
        if len(set(paths)) != 1 or "npm error path " + paths[0] not in e["stderr"]:
            raise AssertionError((root, e))
        e["stderr"] = e["stderr"].replace(paths[0], prefix + "<unique>")
    else:
        if error["message"] != "command failed" or not regex.fullmatch(e["path"]):
            raise AssertionError((root, e))
        e["path"] = prefix + "<unique>"


def invoke(npm, fixture, dest, url, sha, opts, policy, seen, original, kind):
    dest.mkdir(parents=True)
    work = fixture / "work"
    work.mkdir()
    env = isolated_env(work)
    tools = work / "tools"
    tools.mkdir()
    (tools / "npm").write_text('#!/bin/sh\necho wrong-npm > "$HOME/forbidden"; exit 89\n')
    (tools / "npm").chmod(0o755)
    env.update(PATH=str(tools) + ":" + env["PATH"], GIT_CONFIG_NOSYSTEM="1", GIT_ALLOW_PROTOCOL="file",
               GIT_TERMINAL_PROMPT="0", npm_config_logs_max="0", npm_config_audit="false",
               npm_config_fund="false", npm_config_fetch_retries="0")
    expand = lambda s: s.replace("URL", url).replace("SHA", sha)
    if kind == "inherited":
        env["npm_config_ignore_scripts"] = "true"
    if seen:
        env["_PACOTE_NO_PREPARE_"] = expand(seen)
    cwd = work / "project"
    (cwd / "out").mkdir()
    args = dict(offline=True, packDestination=str(cwd / "out"), **opts, **policy)
    if original:
        args["npmBin"] = str(npm / "bin/npm-cli.js")
    cache = work / "home/.npm/_cacache"
    if args.get("cache"):
        cache = work / "cache/_cacache"
        args["cache"] = str(cache)
    data = expand(json.dumps({"spec": url, "opts": args})).encode()
    (dest / "input").write_bytes(data)
    cmd = ["node", "--no-global-search-paths", ROOT / "scripts/js/git-pack.cjs",
           npm / "workspaces/libnpmpack" if original else "vnpm", dest / "return"]
    start = time.time_ns() // 1_000_000
    proc = subprocess.run(cmd, input=data, capture_output=True, cwd=cwd, env=env, timeout=40)
    end = time.time_ns() // 1_000_000
    (dest / "stdout").write_bytes(proc.stdout)
    (dest / "stderr").write_bytes(proc.stderr)
    (dest / "exit").write_text(str(proc.returncode))
    if proc.returncode or (work / "home/forbidden").exists():
        raise AssertionError((dest, proc.returncode, proc.stderr))
    row = json.loads((dest / "return").read_bytes())
    files = normalize_cache(snapshot(work), dest / "cache", start, end, pacote=True)
    (dest / "tree").write_text(repr(files))
    if any("/tmp/git-clone" in path for path in files):
        raise AssertionError((dest, "temporary clone left behind"))
    if kind in ("hook", "install"):
        failure(npm, env, cache, dest, original, row["result"]["error"])
    shutil.rmtree(work)
    return row["result"], row["events"], files, (proc.returncode, proc.stdout, proc.stderr)


def verify(npm, parent, raw, env, item):
    index, (pkg, opts, grants, seen, kind, files) = item
    case = raw / str(index)
    fixture = parent / str(index)
    fixture.mkdir()
    repo = fixture / "source"
    sha = repository(repo, env, pkg, files)
    before = snapshot(repo)
    url = "git+" + repo.as_uri()

    def call(label, original, **flags):
        result = invoke(npm, fixture, case / label, url, sha, {**opts, **flags}, grants, seen, original, kind)
        if before != snapshot(repo):
            raise AssertionError((case, "source changed"))
        return result

    native = call("vnpm", False)
    actions = native[2].get("home/actions")
    if kind in ("ENOTSUP", "EGIT"):
        if native[0]["error"]["own"]["code"] != kind or actions or native[3] != (0, b"", b""):
            raise AssertionError((case, native[0], actions))
        return kind
    js = call("js", True)
    if kind == "denied":
        if not js[2].get("home/actions") or "ok" not in js[0] or actions:
            raise AssertionError((case, "script authorization"))
        same(case, call("ignored", True, ignoreScripts=True), native)
    else:
        same(case, js, native)
    if kind in ("install", "hook"):
        error = native[0]["error"]
        if (error["own"]["code"] != 7 or not actions or
                (error["message"] == "command failed") != (kind == "hook")):
            raise AssertionError((case, error))
        return kind
    payload(native, opts.get("dryRun") is False, "1.0.0", "p")
    scripts = pkg["scripts"]
    expected = []
    if kind in ("match", "inherited") and not opts.get("ignoreScripts"):
        if kind == "match" and not seen and any(k in scripts for k in ("prepare", "prepack", "install", "build")):
            expected.extend(k for k in ALL[:6] if k in scripts)
        if "prepare" in scripts:
            expected.append("prepare")
    with tarfile.open(fileobj=io.BytesIO(base64.b64decode(native[0]["ok"]["bytes"])), mode='r:gz') as tf:
        if expected:
            content = tf.extractfile("package/events").read()
            if content != "".join(x + "\n" for x in expected).encode() or not actions:
                raise AssertionError((case, expected, content))
        elif "package/events" in tf.getnames() or actions:
            raise AssertionError((case, "unexpected script execution"))
    return kind


def local(npm):
    dest = BIN.parent / "differential"
    dest.mkdir(parents=True, exist_ok=True)
    raw = Path(tempfile.mkdtemp(prefix="git-hooks-api-", dir=dest))
    print(raw, flush=True)
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td)
        env = isolated_env(root)
        with ThreadPoolExecutor(max_workers=worker_count()) as pool:
            results = list(pool.map(lambda item: verify(npm, root, raw, env, item), enumerate(cases())))
        print(dict(Counter(results)), flush=True)
        repo = root / "staging"
        sha = repository(repo, env, {"scripts": PREPARE}, {})
        before = snapshot(repo)
        cmd = ["node", "--no-global-search-paths", ROOT / "scripts/js/git-stage.cjs",
               "git+" + repo.as_uri() + "#" + sha, repo]
        proc = subprocess.run(cmd, capture_output=True, cwd=root / "project", env=env, timeout=40)
        (raw / "stage.stdout").write_bytes(proc.stdout)
        (raw / "stage.stderr").write_bytes(proc.stderr)
        if (proc.returncode or proc.stderr or before != snapshot(repo) or
                proc.stdout != b"5 passive frames, 1 authorized stage, 6 path refusals\n"):
            raise AssertionError((cmd, proc.returncode, proc.stdout, proc.stderr))


def check_git_hooks_api(npm):
    with tempfile.TemporaryDirectory(dir=npm.parent) as td:
        proc = subprocess.check_output(["bash", ROOT / "scripts/loopback.sh", sys.executable,
                                        Path(__file__).resolve(), npm], timeout=240, env=isolated_env(Path(td)))
    dest, counts = proc.decode().splitlines()
    expected = {"match": 63, "inherited": 6, "install": 10, "hook": 2, "denied": 24, "EGIT": 2, "ENOTSUP": 6}
    if counts != repr(expected):
        raise AssertionError((dest, counts))
    print(f"Git preparation library: {counts}. Raw traces in {dest}.")


if __name__ == "__main__":
    local(Path(sys.argv[1]))
