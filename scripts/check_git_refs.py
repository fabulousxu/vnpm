"""test/lib/commands/view.js, 'package from git' and semver ranges.
Use the bundled @npmcli/git lines-to-revs and a disposable local source.
"""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
from pathlib import Path
import subprocess
import tempfile

from check_cli import snapshot, worker_count
from check_data import check_values
from check_git_source import pair, source
from reference import BIN
from test_ports import guard


def advertisements():
    for width, head, branch, tag, annotated, pull in product(
            [40, 64], [None, "1", "2", "3"], [None, "1", "2", "4"],
            [None, "1", "3", "4"], [False, True], ["42", "13/7", "0"]):
        rows = []

        def add(key, number):
            if number:
                rows.append(number * width + " " + key)

        add("HEAD", head)
        add("refs/heads/latest", branch)
        add("refs/heads/topic/a", "4")
        add(f"refs/pull/{pull}/head", "2")
        add(f"refs/pull/{pull}/merge", "3")
        for name, number in [("latest", tag), ("v1.0.0", "1"), ("release-v2.0.0", "2"), ("3.1.2-dev.1", "3")]:
            if not number:
                continue
            add("refs/tags/" + name, "a" if annotated else number)
            if annotated:
                add("refs/tags/" + name + "^{}", number)
        names = ["HEAD", "latest", "topic/a", f"pull/{pull}", f"pull/{pull}/head", f"pull/{pull}/merge",
                 "v1.0.0", "release-v2.0.0", "3.1.2-dev.1", "unlisted", "latest^{}", "HEAD~2"]
        names += [row.split()[1] for row in rows]
        yield "\n".join(names), "\n".join(rows)


def check_index(npm, env):
    ads = list(advertisements())
    check_values(npm, env, BIN / "dataProbe", "gitNames", [q + "\n\n" + raw for q, raw in ads], r"""
      const parse = require('@npmcli/git/lib/lines-to-revs.js')
      console.log(JSON.stringify(inputs.map(input => {
        const [keys, raw] = input.split('\n\n')
        const { refs } = parse(raw.split('\n'))
        return keys.split('\n').map(key => refs[key]?.sha ?? null)
      })))
    """, deny_tcp=True)
    check_values(npm, env, BIN / "dataProbe", "gitRefs", [raw for _, raw in ads], r"""
      const parse = require('@npmcli/git/lib/lines-to-revs.js')
      console.log(JSON.stringify(inputs.map(input => {
        const revs = parse(input.split('\n'))
        const versions = Object.fromEntries(Object.entries(revs.versions).map(([key, v]) => [key, {sha: v.sha}]))
        return {versions, 'dist-tags': revs['dist-tags']}
      })))
    """, deny_tcp=True)


def complex_repository(repo, env):
    commits = source(repo, env)
    settings = {**env, "GIT_CONFIG_NOSYSTEM": "1", "GIT_ALLOW_PROTOCOL": "file"}
    for person in ["AUTHOR", "COMMITTER"]:
        for field, value in [("NAME", "Test"), ("EMAIL", "test@localhost"), ("DATE", "2024-03-26T10:01:02+0000")]:
            settings[f"GIT_{person}_{field}"] = value

    def git(*args):
        return subprocess.check_output(guard([], ["git", *args]), cwd=repo, env=settings, stderr=subprocess.PIPE,
                                       timeout=10).decode().strip()

    for name, index in [("latest", 0), ("preview/old", 1), ("r1.3.0", 1), ("aliased", 1)]:
        git("tag", "-a", name, commits[index], "-m", name)
    git("branch", "aliased", commits[0])
    git("branch", "branch/sub", commits[1])
    for ref, index in [("pull/42/head", 0), ("pull/42/merge", 1), ("changes/3", 0), ("heads/stable2", 2)]:
        git("update-ref", "refs/" + ref, commits[index])
    return commits


def complex_refs(commits):
    return [
        "pull/42", "pull/42/head", "pull/42/merge", "refs/pull/42/head", "refs/pull/42/merge",
        "refs/changes/3", "changes/3", "aliased", "refs/heads/aliased", "refs/tags/aliased",
        "branch/sub", "refs/heads/branch/sub", "preview/old", "refs/tags/preview/old",
        "latest", "refs/heads/latest", "refs/tags/latest", "stable", "stable2", "main",
        "HEAD", "HEAD~0", "HEAD~1", "HEAD~2", "HEAD~3", "HEAD^", "HEAD^^", "HEAD^0",
        "main^", "branch/sub~1", "stable~1", "refs/tags/v1.2.0^", "refs/heads/main~1",
        "refs/heads/branch/sub~1", "origin/main", "origin/branch/sub", "origin/main~2",
        "refs/remotes/origin/main", "refs/remotes/origin/branch/sub",
        "semver:*", "semver:^1", "semver:^2", "semver:%3C2", "semver:1.3.0", "semver:1.x",
        "semver:latest", "semver:HEAD", "semver:1.0.0", "semver:1.2.0", "semver:3",
        commits[1], commits[1][:10], commits[1][:10] + "^", commits[1].upper(),
    ]


def check_complex_refs(npm, env, binary, isolated_env):
    check_index(npm, env)
    with tempfile.TemporaryDirectory(dir=npm.parent) as temp:
        repo = Path(temp) / "source"
        commits = complex_repository(repo, env)
        before = snapshot(repo)
        url = "git+" + repo.as_uri()

        def read_package(commit, sub):
            path = "sub/package.json" if sub else "package.json"
            cmd = ["git", "--no-optional-locks", "show", f"{commit}:{path}"]
            return json.loads(subprocess.check_output(guard([], cmd), cwd=repo, env=env, timeout=10))

        docs = {(sha, sub): read_package(sha, sub) for sha, sub in product(commits, [False, True])}
        # git clone -b prefers a branch when the tag has the same basename.
        # The JS layer still reports the tag's id. Check both versions against
        # the respective Git objects, and never count this as CLI equivalence.
        different = {"latest": (1, 0), "refs/tags/latest": (1, 0), "aliased": (0, 1),
                     "refs/tags/aliased": (0, 1), commits[1]: (0, 1)}

        def compare(item):
            i, (ref, sub) = item
            suffix = "::path:sub" if sub else ""
            spec = f"{url}#{ref}{suffix}"
            args = f"view --ignore-scripts --allow-git=all {spec} name version _from _resolved --json"
            a, b = pair(npm, binary, isolated_env, (f"complex-{i}", args))
            if ref not in different:
                if a != b:
                    raise AssertionError((ref, sub, a, b))
                return "match"
            branch, target = different[ref]
            resolved = f"{url}#{commits[target]}" + (suffix if ref == commits[target] else "")

            def output(commit):
                pkg = docs[commits[commit], sub]
                row = {"name": pkg["name"], "version": pkg["version"], "_from": spec, "_resolved": resolved}
                return (0, (json.dumps([row], indent=2) + "\n").encode(), b"")

            if a[:3] != output(branch) or b[:3] != output(target) or a[3] != b[3] or a[1] == b[1]:
                raise AssertionError((ref, sub, output(branch), output(target), a, b))
            return "collision"

        cases = list(product(complex_refs(commits), [False, True]))
        with ThreadPoolExecutor(max_workers=worker_count()) as pool:
            result = list(pool.map(compare, enumerate(cases)))
        if result.count("collision") != 10 or result.count("match") != 98:
            raise AssertionError(result)
        if before != snapshot(repo):
            raise AssertionError("Git source or worktree was modified")
    print("Complex Git refs: 98 exact CLI pairs, 10 branch/tag collisions verified independently.")
