"""Exercise libnpmversion in two identical local Git fixtures per scenario."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
from pathlib import Path
import shutil
import tempfile

from check_cli import worker_count
from check_git import cases, evaluate, GitCase
from reference import ROOT, isolated_env
from test_ports import guard


def pair(npm, item):
    case, preloaded = item
    with tempfile.TemporaryDirectory(dir=npm.parent, prefix="api-git-") as tmp:
        base = Path(tmp)

        def run(source):
            cmd = guard([], ["node", "--no-global-search-paths", ROOT / "scripts/js/version-git.cjs",
                             source / "workspaces/libnpmversion", preloaded])
            return evaluate(case, base, cmd, isolated_env)

        expected = run(npm)
        shutil.rmtree(base / "fixture")
        shutil.rmtree(base / "gitdir")
        actual = run(ROOT)
        if expected != actual:
            raise AssertionError((case, preloaded, {key: (v, actual[key]) for key, v in expected.items()
                                                   if actual[key] != v}))
        if expected["exit"] not in (0, 1) or b'"events":' not in expected["stdout"] or expected["stderr"]:
            raise AssertionError((case, preloaded, expected["stdout"], expected["stderr"]))
        return expected["exit"]


def check_api_git(npm):
    additional = [
        GitCase("major --no-commit-hooks -m 'new: %s %s' --tag-version-prefix=next-", lock="ignored", hook="fail"),
        GitCase("patch --tag-version-prefix=", lock="tracked", hook="ok"),
        GitCase("prepatch --preid alpha.β", lock="tracked"),
        GitCase("1.0.0+build --allow-same-version", hook="ok"),
        GitCase("1.0.0+different"),
        GitCase("from-git", "hello-2.3.4+build", hook="ok"),
        GitCase("patch --force --no-commit-hooks", dirty="staged", hook="fail", lifecycle="success"),
        GitCase("patch --ignore-scripts", dirty="untracked", hook="ok", lifecycle="preversion"),
        GitCase("major --git-tag-version", hook="fail", lifecycle="postversion"),
        GitCase("invalid", dirty="staged", lifecycle="preversion"),
    ]
    items = list(product([*cases(), *additional], ("yes", "no")))
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        codes = list(pool.map(lambda item: pair(npm, item), items))
    if (len(codes), sum(codes)) != (96, 42):
        raise AssertionError(codes)
    print("libnpmversion Git: 96 pairs, including 42 failed calls. Streams, files, status, refs, index and objects match.")
