"""Local-only git+file fixtures. No checkout, history or hook in npm-src."""

from concurrent.futures import ThreadPoolExecutor
import base64
import json
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import tempfile
import time

from check_cli import Case, fixture, snapshot, worker_count
from check_data import check_values
from check_fetch import normalize_cache
from check_fund import viewer_case
from reference import BIN
from test_ports import guard


def check_display(npm, env):
    strings = [f"prefix{chr(c)}suffix" for c in range(256)]
    strings += ["\r\n", "one\r\ntwo\n", "\x00🦊\x9b\x1b[1m\x1b[0m"]
    for params in ["", "0", "1;2", "38;5;255", "012345678", "2;3;4;5;6", "?", "[", " ;", "1;"]:
        strings.extend("text\x1b[" + params + end for end in ["m", "mx", "K", "h", "", "\x00"])
    check_values(npm, env, BIN / "dataProbe", "displayControl", strings, """
      const {formatWithOptions} = require('./lib/utils/format.js')
      console.log(JSON.stringify(inputs.map(s => formatWithOptions({redact: false}, s).slice(0,-1))))
    """)


def check_refs(npm, env):
    versions = ["v1.0.0", "1.2.3", "release-v2.4.5", "rc2.3.0", "v1", "a9.8.7+b", "v2.0.0-beta",
                "test1.2.3-x.y.z", "noversion", "v3.0.1abc", "v1.2.3.4", "v01.002.3", "v0.0.0",
                "v1.2.3-", "3.4.56.7-rc", "release/20.0.1", "v2.3.4-rc.1+hash", "v1.2.3+meta"]
    cases = []
    for i in range(len(versions)):
        for latest in [None, 0, 2, 7]:
            for annotated in [True, False]:
                refs = ["1" * 40 + " HEAD", "1" * 40 + " refs/heads/main"]
                if latest is not None:
                    refs.append(str(latest) * 40 + " refs/heads/latest")
                for n, tag in enumerate((versions[i:] + versions[:i])[:8]):
                    key = "refs/tags/" + tag
                    refs.append((("a" if annotated else str(n)) * 40) + " " + key)
                    if annotated:
                        refs.append((str(n) * 40) + " " + key + "^{}")
                cases.append("\n".join(refs) + "\n")
    check_values(npm, env, BIN / "dataProbe", "gitRefs", cases, """
      const revs = require('@npmcli/git/lib/lines-to-revs.js')
      console.log(JSON.stringify(inputs.map(data => {
        const r = revs(data.split('\\n'))
        const versions = Object.fromEntries(Object.entries(r.versions).map(([k,v]) => [k,{sha:v.sha}]))
        return {versions, "dist-tags": r["dist-tags"]}
      })))
    """)


def source(repo, env):
    repo.mkdir()
    settings = {**env, "GIT_CONFIG_NOSYSTEM": "1", "GIT_ALLOW_PROTOCOL": "file"}
    for person in ["AUTHOR", "COMMITTER"]:
        for field, value in [("NAME", "Test"), ("EMAIL", "test@localhost"), ("DATE", "2024-03-26T10:01:02+0000")]:
            settings[f"GIT_{person}_{field}"] = value

    def git(*args):
        return subprocess.check_output(["git", *args], cwd=repo, env=settings, stderr=subprocess.PIPE,
                                       timeout=10).decode().strip()

    git("init", "-b", "main")
    (repo / "sub").mkdir()
    (repo / "linked").symlink_to("other")
    commits = []
    for version in ["1.0.0", "1.2.0", "2.0.0"]:
        pkg = {"name": "sample", "version": version, "funding": "https://repo.invalid/", "bin": "bin.js"}
        (repo / "package.json").write_text(json.dumps(pkg))
        (repo / "bin.js").write_text("bin" + version)
        (repo / "sub/package.json").write_text(json.dumps({"name": "inner", "version": version}))
        (repo / "sub/文件").write_bytes(b"\x00\xff" + version.encode())
        (repo / "other").write_text("body")
        (repo / "executable").write_text("data")
        (repo / "executable").chmod(0o755)
        (repo / ".npmignore").write_text("other\n")
        git("add", ".")
        git("commit", "-m", "release " + version)
        git("tag", "-a", "v" + version, "-m", "named")
        commits.append(git("rev-parse", "HEAD"))
    git("tag", "stable", commits[1])
    git("branch", "latest", commits[1])
    (repo / "package.json").write_text("{}")
    (repo / "untracked").write_text("excluded")
    return commits


def cases(repo, commits):
    url = "git+" + repo.as_uri()
    for ref in ["", "#HEAD", "#main", "#HEAD~1", "#latest", "#refs/heads/main", "#stable", "#v1.0.0",
                "#refs/tags/v1.2.0", "#semver:^1", "#semver:1.0.0", "#semver:*", "#semver:%3E%3D2",
                "#path:sub", "#v1.0.0::path:sub", "#" + commits[0], "#" + commits[1][:9],
                "#" + commits[2] + "::path:sub", "#semver:^7", "#absent", "#not-a-tag", "#abc:123"]:
        for fields in ["--json", "name version _from _resolved", ""]:
            yield f"view --ignore-scripts --allow-git=all {url}{ref} {fields}"
    for policy in ["", "--allow-git=none", "--allow-git=root", "--allow-git=all"]:
        for command in ["view", "fund", "cache add"]:
            flags = "--no-browser" if command == "fund" else "--json"
            for ref in ["", "#v1.0.0", "#not-a-tag", "#semver:^7"]:
                yield f"{command} --ignore-scripts {policy} {url}{ref} {flags}"
        for ref in ["", "#path:sub", "#v1.0.0", "#semver:^1"]:
            yield f"diff --ignore-scripts {policy} --diff={url}{ref} --diff={url}#v1.2.0 --diff-name-only"
    for suffix in ["", "--diff-name-only", "--color=always", "--diff-unified=0", "package.json"]:
        yield f"diff --allow-git=all --ignore-scripts --diff={url}#v1.0.0 --diff={url}#main {suffix}"
    for ref in ["", "#semver:1", "#semver:5"]:
        yield f"view --allow-git=root p@{url}{ref} --json"


def library(npm, args):
    """Wait for normal event-loop completion, independently of CLI process.exit."""
    js = """
      const diff = require(process.argv[1] + '/workspaces/libnpmdiff')
      const {formatWithOptions} = require(process.argv[1] + '/lib/utils/format.js')
      const args = process.argv.slice(2)
      const specs = args.filter(s => s.startsWith('--diff=')).map(s => s.slice(7))
      const opts = {
        cache: process.env.npm_config_cache + '/_cacache', allowGit: 'all',
        ignoreScripts: true, offline: true, color: args.includes('--color=always'),
        diffNameOnly: args.includes('--diff-name-only'), diffFiles: args.filter(s => !s.startsWith('-')),
        diffUnified: args.includes('--diff-unified=0') ? 0 : 3
      }
      diff(specs, opts).then(result => process.stdout.write(formatWithOptions({}, result)))
    """
    return ["node", "--no-global-search-paths", "-e", js, npm, *shlex.split(args)[1:]]


def pair(npm, binary, isolated_env, item, library_mode=False):
    i, args = item
    files = {"project/package.json": '{"name":"here","version":"1.2.3"}'}
    options = {"GIT_ALLOW_PROTOCOL": "file", "GIT_CONFIG_NOSYSTEM": "1"}
    if args.startswith(("fund","bugs ","docs ","repo ")):
        tools = ("git", "git-upload-pack", "basename", "sed", "uname", "tr", "cat", "grep", "mkdir", "pwd",
                 "sort", "cut", "head", "rm", "wc", "dirname", "expr", "touch", "printf", "test")
        links = {f"bin/{name}": shutil.which(name) for name in tools}
        case = viewer_case(args, files, links=links, env=options)
    else:
        case = Case(args, files=files, env=options)
    outputs = []
    with tempfile.TemporaryDirectory(dir=npm.parent) as temp:
        root = Path(temp) / "fixture"
        for label, command in [("npm", ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]),
                               ("vnpm", [binary])]:
            root.mkdir()
            cwd, env = fixture(case, root, isolated_env)
            start = time.time_ns() // 1_000_000
            argv = [*command, *shlex.split(args)]
            if library_mode and label == "npm":
                argv = library(npm, args)
                label = "libnpmdiff"
            run = subprocess.run(guard([], argv), cwd=cwd, env=env,
                                 capture_output=True, timeout=40)
            end = time.time_ns() // 1_000_000
            tree = snapshot(root)
            if any("index-v5/" in k for k in tree):
                suffix = "-check" if library_mode else ""
                raw = BIN.parent / "git-source-raw" / f"{i}-{label}{suffix}"
                tree = normalize_cache(tree, raw, start, end, pacote=True)
            outputs.append((run.returncode, run.stdout, run.stderr, tree))
            shutil.rmtree(root)
    return outputs


def assert_cleanup_boundary(i, npm, vnpm):
    # The actual CLI can exit during fs.rm. Account for the complete delta
    # separately. No cleanup-boundary case counts as a successful CLI match.
    if npm[:3] != vnpm[:3] or npm[0] != 0:
        raise AssertionError((i, npm[:3], vnpm[:3]))
    a, b = npm[3], vnpm[3]
    if any("git-clone" in name for name in b) or not b.items() <= a.items():
        raise AssertionError((i, "unexpectedly changed or missing file"))
    extra = {}
    for key in sorted(a.keys() - b.keys()):
        if not re.fullmatch(r"cache/_cacache/tmp/git-clone[A-Za-z0-9]{6}(?:/.*)?", key):
            raise AssertionError((i, key))
        value = a[key]
        extra[key] = [base64.b64encode(v).decode() if isinstance(v, bytes) else v for v in value]
    raw = BIN.parent / "git-source-raw" / f"{i}-npm"
    (raw / "leftovers.json").write_text(json.dumps(extra))
    return len(extra)


def check_git_source(npm, env, binary, isolated_env):
    check_display(npm, env)
    check_refs(npm, env)
    with tempfile.TemporaryDirectory(dir=npm.parent) as temp:
        repo = Path(temp) / "source"
        commits = source(repo, env)
        before = snapshot(repo)
        samples = list(cases(repo, commits))

        def compare(item):
            boundary = item[1].startswith("diff ") and "--allow-git=all" in item[1]
            if boundary:
                count = assert_cleanup_boundary(item[0], *pair(npm, binary, isolated_env, item))
            a, b = pair(npm, binary, isolated_env, item, library_mode=boundary)
            if a != b:
                diff = [k for k in a[-1].keys() | b[-1].keys() if a[-1].get(k) != b[-1].get(k)]
                raise AssertionError((item, a[:3], b[:3], diff[:4]))
            return count if boundary else None

        with ThreadPoolExecutor(max_workers=worker_count()) as pool:
            residues = [n for n in pool.map(compare, enumerate(samples)) if n is not None]
        if before != snapshot(repo):
            raise AssertionError("Git source or worktree was modified")
    print(f"Local Git: {len(samples)-len(residues)} CLI and {len(residues)} libnpmdiff cases match. "
          f"Separate upstream CLI temporary file counts: {residues}")
