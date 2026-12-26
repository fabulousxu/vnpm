"""Check offline path: selectors in a disposable, scriptless git+file repository.

Upstream: test/lib/commands/view.js ("package from git"),
node_modules/npm-package-arg/lib/npa.js and node_modules/pacote/lib/git.js.
"""

import argparse
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import shlex
import tempfile

from check_cli import snapshot, worker_count
from check_git_attributes import git
from check_git_source import pair
from reference import BIN, REVISION, export_reference, isolated_env


# The expected manifest is specified independently of path normalization.
PATHS = (
    ("", "root"), ("/", "root"), (".", "root"), ("./", "root"),
    ("apps/pkg", "child"), ("apps//pkg", "child"), ("apps/./pkg", "child"),
    ("./apps/pkg", "child"), ("apps/pkg/.", "child"), ("apps/pkg/", "child"),
    ("/apps/pkg/", "child"), ("./apps/./pkg/.", "child"),
    (".hidden", "hidden"), ("./.hidden/.", "hidden"),
)


def repository(repo, env):
    repo.mkdir()
    git(repo, env, "init", "-q", "--template=", "-b", "main")
    commits = {}
    for version in ("1.0.0", "2.0.0", "3.0.0"):
        for directory, name in (("", "root"), ("apps/pkg", "child"), (".hidden", "hidden")):
            manifest = repo / directory / "package.json"
            manifest.parent.mkdir(parents=True, exist_ok=True)
            manifest.write_text(json.dumps({"name": "checkout-" + name, "version": version}))
        if version == "3.0.0":
            break  # Leave the working tree dirty to detect accidental filesystem reads.
        git(repo, env, "add", ".")
        git(repo, env, "commit", "-qm", version)
        git(repo, env, "tag", "v" + version)
        commits[version] = git(repo, env, "rev-parse", "HEAD").decode().strip()
    return commits


def cases(repo, commits):
    url = "git+" + repo.as_uri()
    first = commits["1.0.0"]
    for ref, version in (("", "2.0.0"), ("main", "2.0.0"), ("v1.0.0", "1.0.0"),
                         ("semver:^1", "1.0.0"), (first, "1.0.0"), (first[:9], "1.0.0")):
        for path, package in PATHS:
            spec = url + "#" + (ref + "::" if ref else "") + "path:" + path
            resolved = spec if ref == commits[version] else url + "#" + commits[version]
            expected = [{"name": "checkout-" + package, "version": version,
                         "_from": spec, "_resolved": resolved}]
            yield spec, "all", (json.dumps(expected, indent=2) + "\n").encode()
    for path in (".", "apps/./pkg"):
        yield url + "#path:" + path, "none", None


def check_git_checkout_matrix(npm, env, binary, isolated_env):
    with tempfile.TemporaryDirectory(dir=npm.parent) as directory:
        repo = Path(directory) / "repository"
        commits = repository(repo, env)
        before = snapshot(repo)
        samples = list(cases(repo, commits))

        def compare(item):
            i, (spec, policy, expected) = item
            args = ["view", "--offline", "--ignore-scripts", "--allow-git=" + policy,
                    spec, "name", "version", "_from", "_resolved", "--json"]
            # pair uses guard([]), file-only Git and the same fresh fixture path
            # for both CLIs. These metadata reads must create no cache index.
            a, b = pair(npm, binary, isolated_env, (f"checkout-{i}", shlex.join(args)))
            if any("index-v5/" in key for result in (a, b) for key in result[3]):
                raise AssertionError((spec, "unexpected cache index"))
            if expected is None:
                if a[0] != 1 or b"EALLOWGIT" not in a[2]:
                    raise AssertionError((spec, policy, "unexpected npm denial", a[:3]))
            elif a[:3] != (0, expected, b""):
                raise AssertionError((spec, "unexpected npm manifest", expected, a[:3]))
            if a != b:
                changed = {key: (a[3].get(key), b[3].get(key))
                           for key in sorted(a[3].keys() | b[3].keys()) if a[3].get(key) != b[3].get(key)}
                return spec, policy, a[:3], b[:3], changed
            return None

        with ThreadPoolExecutor(max_workers=worker_count()) as pool:
            mismatches = [result for result in pool.map(compare, enumerate(samples)) if result]
        if snapshot(repo) != before:
            raise AssertionError("Git repository or dirty working tree changed")
        if mismatches:
            raise AssertionError(f"{len(mismatches)}/{len(samples)} checkout mismatches\n" +
                                 "\n".join(map(repr, mismatches)))
    print(f"Local Git checkout: {len(samples)} offline CLI cases match npm {REVISION}.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, default=BIN / "vnpm")
    args = parser.parse_args()
    binary = args.binary.resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="vnpm-checkout-") as directory:
        root = Path(directory)
        npm = root / "npm"
        export_reference(npm)
        check_git_checkout_matrix(npm, isolated_env(root), binary, isolated_env)


if __name__ == "__main__":
    main()
