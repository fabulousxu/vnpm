"""Exercise checkout bytes in disposable Git repositories with no custom filters.

Related to test/lib/commands/view.js 'package from git' and the bundled
@npmcli/git/lib/clone.js branch, tag and full-clone paths.
"""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import io
import json
from pathlib import Path
import subprocess
import tarfile
import tempfile

from check_cli import snapshot, worker_count
from check_git_prepare import sample, run_pair, compare
from check_git_remote import execute
from check_git_source import assert_cleanup_boundary
from reference import BIN
from test_ports import guard


def git(repo, env, *args, data=None):
    settings = {**env, "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
                "GIT_ATTR_NOSYSTEM": "1", "GIT_ALLOW_PROTOCOL": "file", "GIT_TERMINAL_PROMPT": "0",
                "LC_ALL": "C"}
    for who in ("AUTHOR", "COMMITTER"):
        settings.update({f"GIT_{who}_NAME": "Test", f"GIT_{who}_EMAIL": "test@localhost",
                         f"GIT_{who}_DATE": "2024-02-03T10:01:03+0000"})
    cmd = ["/usr/bin/git", "--no-optional-locks", "--no-replace-objects", "-c", "core.hooksPath=/dev/null", *args]
    return subprocess.check_output(guard([], cmd), cwd=repo, env=settings, input=data, timeout=20,
                                   stderr=subprocess.PIPE)


def checkout_files(repo, env, attrs, blobs):
    """Store the literal blobs to include mixed endings that git add would normalize."""
    repo.mkdir()
    git(repo, env, "init", "-b", "main", "-q", "--template=")
    files = {}
    for i, data in enumerate(blobs):
        sha = git(repo, env, "hash-object", "-w", "--stdin", data=data).decode().strip()
        for j in range(len(attrs)):
            files[f"r{j:02}/p{i:03}"] = sha
    control = "".join(f"r{j:02}/** {attr}\n" for j, attr in enumerate(attrs))
    files[".gitattributes"] = git(repo, env, "hash-object", "-w", "--stdin", data=control.encode()).decode().strip()
    index = b"".join(f"100644 {v}\t{k}\0".encode() for k, v in files.items())
    git(repo, env, "update-index", "-z", "--index-info", data=index)
    git(repo, env, "checkout-index", "--all", "--force")
    for j, attr in enumerate(attrs):
        for i, data in enumerate(blobs):
            name = f"r{j:02}/p{i:03}"
            yield attr, name, data, files[name], (repo / name).read_bytes()


def check_bytes(npm, env):
    rules = ["eol=crlf", "text eol=crlf", "text=auto eol=crlf", "-text eol=crlf", "crlf eol=crlf",
             "-crlf eol=crlf", "crlf=input eol=crlf", "text=foo eol=crlf", "text=auto", "text", "crlf",
             "crlf=input", "binary eol=crlf", "text -crlf eol=crlf", "text=auto -crlf eol=crlf",
             "text=true eol=crlf", "text=auto eol=lf", "eol=lf", "eol=native", "text=auto eol=CRLF",
             "text=auto eol=crlf !text", "crlf=auto eol=crlf", "text=bad -crlf eol=crlf",
             "text=input -crlf eol=crlf", "text=set eol=crlf", "text=unspecified -crlf eol=crlf"]
    bodies = [b"abc\ndef\n", b"a\r\nb\n", b"a\rb\n", b"a\0b\n", b"\xff\n", b"\t\n", b"\x7f\n", b"\b\n",
              b"\f\n", b"\x1b\n", b"\x1a\n", b"\n\x1a", b"\n"*129+b"\1", b"\n\r", b"\n\n", b"a\r\r\n\n",
              b"x\r\n", b"", b"a"]
    bodies += [b"a"*n + b"\1\n" for n in (126, 127, 128, 129)]
    bodies += [b"a"*n + b"\n\1" for n in (127, 128, 129)]
    sequences = [bytes([n]) + b"\n" for n in range(256)]
    with tempfile.TemporaryDirectory(dir=npm.parent) as temp:
        trials = []
        for folder, attrs, blobs in [("mixed", rules, bodies), ("byte", ["text=auto eol=crlf"], sequences)]:
            work = Path(temp) / folder
            rows = list(checkout_files(work, env, attrs, blobs))
            fields = ["text", "crlf", "eol"]
            paths = b"".join(name.encode() + b"\0" for _, name, *_ in rows)
            records = git(work, env, "check-attr", "--cached", "-z", "--stdin", *fields, data=paths)
            chunks = iter(records.decode().split("\0"))
            for attr, name, raw, _, expected in rows:
                values = []
                for key in fields:
                    if (next(chunks), next(chunks)) != (name, key):
                        raise AssertionError(("attribute order", name, key))
                    values.append(next(chunks))
                string = "\n".join([*values, raw.decode("latin-1")])
                trials.append((attr, string, expected, 2 * len(raw) - len(expected)))
            if list(chunks) != [""]:
                raise AssertionError("unexpected git check-attr records")
        data = json.dumps([row[1] for row in trials]).encode()
        lines = subprocess.check_output(guard([], [BIN / "dataProbe", "gitCheckout"]), input=data,
                                        cwd=npm, env=env, timeout=30)
        for (attr, text, expected, left), got in zip(trials, json.loads(lines), strict=True):
            if got != [list(expected), left, 1]:
                raise AssertionError((attr, text, expected, left, got))
        print(f"Git checkout: {len(trials)} byte sequences and exact allocation budgets match.")


def cli_cases():
    for attrs in ["text eol=crlf", "eol=crlf", "text=auto eol=crlf", "text eol=lf",
                  "-text eol=crlf", "crlf=auto eol=crlf"]:
        files = {
            ".gitattributes": f"*.txt {attrs}\n*.bin binary\nsub/*.md text eol=crlf\n",
            "hello.txt": "a\nb\n", "world.txt": "mixed\n世界\r\n", "bytes.txt": "a\0b\n",
            "keep.bin": "\0data\n", "sub/.gitattributes": "keep.txt -text\nlocal.md eol=lf\n",
            "sub/普通.txt": "文本\n", "sub/keep.txt": "local\n", "sub/r.txt": "。\n\n",
            "sub/note.md": "header\n", "sub/local.md": "header\n",
            "sub/package.json": '{"name":"nested","version":"1.2.0"}\n',
        }
        for path in ["", "#path:sub"]:
            for cmd in ["pack URL --json", "pack URL --json --dry-run", "i URL --json --no-progress",
                        "diff --diff=URL --diff=. --diff-name-only"]:
                yield sample(cmd.replace("URL", "URL" + path) + " --ignore-scripts", {}, files=files)


def verify_cli(npm, env, binary, isolated_env):
    def check(item):
        i, data = item
        return compare(*run_pair(npm, env, binary, isolated_env, (f"attrs-{i}", data)))
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        counts = list(pool.map(check, enumerate(cli_cases())))
    print(f"Checkout attributes: {counts.count(0)} direct CLI matches, "
          f"{sum(n > 0 for n in counts)} full matches after upstream clone cleanup.")


def pinned_cases(npm, env, binary, isolated_env):
    """Test historical attributes against a conflicting worktree and private local settings."""
    totals = []
    with tempfile.TemporaryDirectory(dir=npm.parent) as temp:
        base = Path(temp)
        repo = base / "repo"
        repo.mkdir()
        git(repo, env, "init", "-q", "-b", "main", "--template=")
        pkg = '{"name":"attrs","version":"1.0.0"}\n'
        for folder in [repo, repo / "src"]:
            folder.mkdir(exist_ok=True)
            (folder / "package.json").write_text(pkg)
            (folder / "value.txt").write_bytes(b"a\nb\n")
            (folder / "keep.txt").write_bytes(b"old\n")
        (repo / "src/.gitattributes").write_text("keep.txt -text\n")
        rules = repo / ".gitattributes"
        for tag, value in [("old", "*.txt text eol=crlf\n"), ("new", "*.txt text eol=lf\n")]:
            rules.write_text(value)
            git(repo, env, "add", ".")
            git(repo, env, "commit", "-qm", tag)
            git(repo, env, "tag", tag)
        rules.write_text("value.txt -text\n")
        (repo / ".git/info").mkdir(exist_ok=True)
        (repo / ".git/info/attributes").write_text("*.txt -text\n")
        before = snapshot(repo)
        for tag, sub, fixed in product(["old", "new", "HEAD~1"], [False, True], [False, True]):
            key = f"attribute-tree-{tag}-{sub}-{fixed}"
            revision = git(repo, env, "rev-parse", tag).decode().strip() if fixed else tag
            url = "git+" + repo.as_uri() + "#" + revision + ("::path:src" if sub else "")
            cmd = f"pack {url} --allow-git=all --json --ignore-scripts"

            def run(lean, drain):
                label = key + ("-drain" if drain else "")
                result, requests = execute(npm, binary, isolated_env, None, None, "file", base / "fixture",
                                           label, cmd, lean, drain=drain)
                if requests or result[0] != 0:
                    raise AssertionError((key, lean, drain, requests, result[:3]))
                data = result[3]["project/attrs-1.0.0.tgz"][2]
                expected = b"a\nb\n" if tag == "new" else b"a\r\nb\r\n"
                keep = b"old\n" if tag == "new" or sub else b"old\r\n"
                with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as archive:
                    # libnpmpack re-parses manifest._resolved. A named ref loses
                    # ::path:src there, so its archive includes the whole tree.
                    # Keep checking the requested file and every sibling as well.
                    root = "package/"
                    nested = "package/src/"
                    folders = [root] if sub and fixed else [root, nested]
                    names = [p + name for p in folders
                             for name in [".gitattributes", "package.json", "keep.txt", "value.txt"]]
                    if sorted(archive.getnames()) != sorted(names):
                        raise AssertionError((key, lean, drain, names, archive.getnames()))
                    selected = nested if sub and not fixed else root
                    checks = [(selected + "value.txt", expected), (selected + "keep.txt", keep)]
                    for folder in folders:
                        nested_rule = folder == nested or sub and fixed
                        body = b"old\n" if tag == "new" or nested_rule else b"old\r\n"
                        checks.extend([(folder + "value.txt", expected), (folder + "keep.txt", body)])
                    for name, body in checks:
                        got = archive.extractfile(name).read()
                        if got != body:
                            raise AssertionError((key, lean, drain, name, body, got))
                return result

            raw = run(False, False)
            js = run(False, True)
            vnpm = run(True, False)
            totals.append(assert_cleanup_boundary(key, raw, js))
            if js != vnpm or before != snapshot(repo):
                raise AssertionError((key, js, vnpm))
    print(f"Historical attributes: {len(totals)} pairs match pinned blobs, archives and source snapshots. "
          f"Separate upstream temporary file counts: {totals}")


def check_git_attributes(npm, env, binary, isolated_env):
    check_bytes(npm, env)
    verify_cli(npm, env, binary, isolated_env)
    pinned_cases(npm, env, binary, isolated_env)
