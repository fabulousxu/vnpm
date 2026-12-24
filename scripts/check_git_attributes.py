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


def identifiers():
    for body in [b"", b"xyz", b" ", b"\n", b"Id", b"Id:$", b"Id:", b"Id: ", b"Id:  ",
                 b"Id: abc", b"Id:abc", b"Id:abc ", b"Id:abc foo", b"Id: abc   ", b"Id:a b c",
                 b"Id:\tfoo bar", b"Id: a\tb ", b"Id: a\n", b"Id: abc\r", b"Id: abc\nxyz", b"Id: " + b"f"*40 + b" "]:
        yield b"$" + body + b"$"
    yield from [b"$Id$", b"$id$", b"$$Id$$", b"$Id$$Id$", b"$Id$Id$", b"$Id:x$Id$", b"$Id:\n$Id$",
                b"$Id:abc", b"$Id:a\0b$", b"$Id:\nabc$ xx $Id$ foo", b"$Id: foreign x $Id$",
                b"$Id: \t$ $Id: a $ ", b"x\r\n$Id$\n", b"\xff$Id$\x00a"]


def ident_bodies():
    yield from identifiers()
    for left, right in product([b"", b"$$Id$ ", b"$Id$ ", b"$Id: hi there $ ", b"$Id:\n ", b"$Id: "],
                               [b"$$Id$", b"$Id$", b"$Id: abc def$", b"$Id:\n$", b"$I$Id$", b"$Ida$Id$",
                                b"$Id: x y$Id$", b"$Id:hi$", b"$Id$$Id$"]):
        yield left + right
    for left, mid, right in product([b"", b"a", b" ", b"\t"], [b"", b"a", b" ", b"\r", b"\t", b"\v", b"\0"],
                                    [b"", b" ", b"z", b"z "]):
        yield b"$Id:" + left + b"x" + mid + right + b"$"
    yield from [b"$Id: " + b"a" * i + b" $" for i in [39, 40, 41, 64, 128, 500]]
    for b in range(256):
        yield b"$Id: a" + bytes([b]) + b"b $\n"
    yield b"$Id$"*200
    yield b"$Id:\n" * 100 + b"$Id$"


def check_ident(npm, env):
    rules = ["ident", "ident eol=crlf", "ident text=auto eol=crlf", "-ident", "!ident eol=crlf", "ident text=auto", "ident text=auto eol=lf",
             "ident -text", "ident text eol=crlf", "ident crlf=auto eol=crlf"]
    bodies = list(ident_bodies())
    with tempfile.TemporaryDirectory(dir=npm.parent) as temp:
        work = Path(temp) / "files"
        rows = list(checkout_files(work, env, rules, bodies))
        keys = ["ident", "text", "crlf", "eol"]
        paths = b"".join(name.encode() + b"\0" for _, name, *_ in rows)
        records = git(work, env, "check-attr", "--cached", "-z", "--stdin", *keys, data=paths)
        chunks = iter(records.decode().split("\0"))
        inputs = []
        for _, name, body, oid, expected in rows:
            values = []
            for key in keys:
                if (next(chunks), next(chunks)) != (name, key):
                    raise AssertionError((key, name))
                values.append(next(chunks))
            inputs.append("\n".join([values[0], oid, *values[1:], body.decode("latin-1")]))
        if list(chunks) != [""]:
            raise AssertionError("unexpected extra fields")
        lines = subprocess.check_output(guard([], [BIN / "dataProbe", "gitIdent"]), input=json.dumps(inputs).encode(),
                                        cwd=npm, env=env, timeout=45)
        for (rule, path, raw, oid, expected), got in zip(rows, json.loads(lines), strict=True):
            if got != list(expected):
                raise AssertionError((rule, path, raw, oid, expected, got))
    print(f"Git ident: {len(rows)} raw byte conversions match checkout-index.")


def ident_cli_cases():
    for mode in ["ident", "ident text=auto", "ident text eol=crlf",
                 "ident text=auto eol=crlf", "-ident"]:
        data = {
            ".gitattributes": f"*.txt {mode}\n*.dat binary ident\n",
            "single.txt": "x$Id$y\n", "multi.txt": "题\n$Id$$Id$ 中文\n",
            "partial.txt": "$I$Id$ $$Id$ $Id:unfinished\n$Id$\n",
            "nested/.gitattributes": "skip.txt -ident\n*.data ident\n",
            "nested/skip.txt": "$Id$\n", "nested/extra.data": "$Id$\n",
            "nested/bytes.dat": "a\0$Id$\n\0",
        }
        for cmd in ["pack URL --json", "pack URL --dry-run --json", "i URL --json --no-progress",
                    "diff --diff=URL --diff=."]:
            yield sample(cmd + " --ignore-scripts", {}, files=data)


def check_ident_cli(npm, env, binary, isolated_env):
    def check(item):
        i, data = item
        return compare(*run_pair(npm, env, binary, isolated_env, (f"ident-{i}", data)))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        counts = list(pool.map(check, enumerate(ident_cli_cases())))
    print(f"Git ident: {counts.count(0)} direct CLI matches, "
          f"{sum(n > 0 for n in counts)} full matches after upstream clone cleanup.")


def literal_cases():
    attrs = [
        "text=unset eol=crlf", "-text eol=crlf", "crlf=unset eol=crlf", "-crlf eol=crlf",
        "text=set -crlf eol=crlf", "text -crlf eol=crlf", "ident=set", "ident", "-ident",
        "text=unset crlf=auto eol=crlf", "text=set crlf=auto eol=crlf", "ident=unset", "ident=unspecified",
        "text=unset -crlf eol=crlf", "text=unset text eol=crlf", "text -text text=unset eol=crlf",
    ]
    for attr in attrs:
        for cmd in ["pack URL --json", "i URL --json --no-progress"]:
            files = {".gitattributes": f"*.txt {attr}\n", "value.txt": "hello $Id$\n", "bin.txt": "a\0b\n"}
            yield sample(cmd + " --ignore-scripts", {}, files=files)

    for control in [
        '[attr]local text=unset ident=set eol=crlf\n*.txt local\n',
        '[attr]local ident text eol=crlf\n*.txt local ident=set -text\n',
        '   *.txt\ttext=unset\tident=set\teol=crlf\r\n',
        '# *.txt text=unset ident=set\n*.txt text ident eol=crlf\n',
        '"one text=unset space.txt" ident text=unset eol=crlf\n',
        '"q\\" ident=set name.txt" ident text eol=crlf\n',
        'text=unset ident eol=crlf\nident=set ident eol=crlf\n',
        '*.txt text=unset ident=set\none.txt !text ident eol=crlf\n',
        '*.txt text=unset ident=set\n*.txt ident text eol=crlf\n',
        '*.txt text=set !crlf crlf=unset eol=crlf ident=setx\n',
    ]:
        files = {
            ".gitattributes": control,
            "nested/.gitattributes": "one.txt ident=set text=unset eol=crlf\n",
            **{path: "hello $Id$\n" for path in [
                "text=unset", "ident=set", "one text=unset space.txt", 'q" ident=set name.txt',
                "one.txt", "nested/one.txt", "nested/regular.txt",
            ]},
        }
        for cmd in ["pack URL --json", "i URL --json --no-progress"]:
            yield sample(cmd + " --ignore-scripts", {}, files=files)


def verify_literal(npm, env, binary, isolated_env):
    def check(item):
        i, data = item
        return compare(*run_pair(npm, env, binary, isolated_env, (f"literal-{i}", data)))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        counts = list(pool.map(check, enumerate(literal_cases())))
    print(f"Git literal attributes: {counts.count(0)} direct CLI matches, "
          f"{sum(n > 0 for n in counts)} full matches after upstream clone cleanup.")


WIDE = [
    "UTF-16", "UTF16", "UTF-16LE", "UTF16LE", "utf-16Be", "UTF16BE",
    "utf-16le-bom", "UTF16LE-BOM", "UTF-16BE-BOM", "utf16be-bom",
    "UTF-32", "UTF32", "UTF-32LE", "UTF32LE", "UTF-32BE", "UTF32BE",
]
ENCODING_OPTIONS = ["", " ident", " ident text eol=crlf", " ident text=auto eol=crlf",
                    " -text ident", " text eol=lf", " text=auto"]


def check_encoding(npm, env):
    names = [*WIDE, "utf8", "UTF-8", "UTF16-LE", "UTF-16-BOM", "UTF-32LE-BOM", "BAD-CODEC", "US-ASCII"]
    rules = ["working-tree-encoding=" + name + flags for name, flags in product(names, ENCODING_OPTIONS)]
    data = [b"", b"\0", b"\n", b"\r", b"\n\r", b"a\r\nb\n", b"abc\0d\n", b"\xef\xbb\xbf", b"\xff",
            b"\xed\xa0\x80", b"A\xc0\x80", b"\xe2\x82", b"\xf4\x90\x80\x80", b"$I$Id$\n", b"$Id$\xff\n",
            b"$Id:\tcomplex value$\n", b"$$Id$\r", b"ab$Id$cd\n", "🧡$Id$中\n".encode(), "é\n".encode()]
    data += [chr(n).encode() for n in [1, 127, 128, 2047, 2048, 0xd7ff, 0xe000, 0xfffe, 0xffff,
                                       0x10000, 0x103ff, 0x10400, 0x10fffe, 0x10ffff]]
    with tempfile.TemporaryDirectory(dir=npm.parent) as temp:
        work = Path(temp) / "wide"
        rows = list(checkout_files(work, env, rules, data))
        keys = ["working-tree-encoding", "ident", "text", "crlf", "eol"]
        paths = b"".join(name.encode() + b"\0" for _, name, *_ in rows)
        records = git(work, env, "check-attr", "--cached", "-z", "--stdin", *keys, data=paths)
        chunks = iter(records.decode().split("\0"))
        inputs = []
        for _, name, body, oid, _ in rows:
            values = []
            for key in keys:
                if (next(chunks), next(chunks)) != (name, key):
                    raise AssertionError((key, name))
                values.append(next(chunks))
            inputs.append("\n".join([*values[:2], oid, *values[2:], body.decode("latin-1")]))
        if list(chunks) != [""]:
            raise AssertionError("unexpected encoding fields")
        lines = subprocess.check_output(guard([], [BIN / "dataProbe", "gitEncoding"]),
                                        input=json.dumps(inputs).encode(), cwd=npm, env=env, timeout=45)
        for (rule, path, raw, oid, expected), got in zip(rows, json.loads(lines), strict=True):
            if got != list(expected):
                raise AssertionError((rule, path, raw, oid, expected, got))
    print(f"Git encoding: {len(rows)} byte conversions match checkout-index.")


LEGACY = [
    "ISO-8859-1", "latin1", "LATIN-1", "ISO8859-1", "ISO_8859-1", "ISO88591", "ISO_8859-1:1987",
    "ISO-IR-100", "L1", "IBM819", "CP819", "CSISOLATIN1",
    "ISO-8859-15", "latin9", "LATIN-9", "ISO8859-15", "ISO_8859-15", "ISO885915",
    "iso_8859-15:1998", "ISO-IR-203", "CP1252", "Windows-1252", "MS-ANSI",
    "UCS2", "UCS-2", "UCS-2LE", "UCS-2BE", "UCS4", "UCS-4", "UCS-4LE", "UCS-4BE",
]
LEGACY_CONTROLS = ["CP-1252", "windows1252", "UCS2LE", "UCS4BE", "L9", "LATIN0", "CP923"]


def legacy_bytes(npm, env):
    symbols = "€‚ƒ„…†‡ˆ‰Š‹ŒŽ‘’“”•–—˜™š›œžŸ"
    all_chars = [chr(i) for i in range(256)] + list(symbols)
    common = ["", "é€Ÿ\r\n", "aé\n中", "中é\n", "é🧡", "🧡é", "$Id$\né", "$I$Id$\n",
              "æœ", "¤¦¨´¸¼½¾", "\u0081é", "ÿ\0é", symbols]
    cases = []
    for names, values in [
        (["ISO-8859-1", "ISO-8859-15", "CP1252"], all_chars),
        ([*LEGACY, *LEGACY_CONTROLS], common),
    ]:
        bodies = [v.encode() for v in values] + [b"\xff", b"A\xed\xa0\x80", b"\xc3\xa9\xfe"]
        cases.append((names, bodies))
    checkout_encoding_bytes(npm, env, "legacy", cases)


def checkout_encoding_bytes(npm, env, label, cases):
    total = 0
    for names, bodies in cases:
        for j, flags in enumerate([" ident text eol=crlf", " ident text=auto eol=crlf", " ident"]):
            rules = ["working-tree-encoding=" + name + flags for name in names]
            with tempfile.TemporaryDirectory(dir=npm.parent) as temp:
                rows = list(checkout_files(Path(temp) / "legacy", env, rules, bodies))
                inputs = []
                for rule, path, body, oid, _ in rows:
                    name = rule.split("=", 1)[1].split()[0]
                    text = ["set", "auto", "unspecified"][j]
                    eol = "crlf" if j < 2 else "unspecified"
                    inputs.append("\n".join([name, "set", oid, text, "unspecified", eol, body.decode("latin-1")]))
                lines = subprocess.check_output(guard([], [BIN / "dataProbe", "gitEncoding"]),
                                                input=json.dumps(inputs).encode(), cwd=npm, env=env, timeout=45)
                for (rule, path, raw, oid, expected), got in zip(rows, json.loads(lines), strict=True):
                    if got != list(expected):
                        raise AssertionError((rule, path, raw, oid, expected, got))
                total += len(rows)
    print(f"Git {label} encoding: {total} byte conversions match checkout-index.")


CHINESE = [
    "GB2312", "CN-GB", "EUC-CN", "EUCCN", "CSGB2312", "GBK", "GB13000", "cp936", "MS936", "windows-936",
    "GB18030", "Big5", "BIG-5", "BIG-FIVE", "BIGFIVE", "CN-BIG5", "CP950",
]
CHINESE_BODIES = [
    b"", b"bad\xff\n", b"\0\n$Id$", *[s.encode() for s in [
        "中文\n$Id$\n", "電腦軟體\r\n", "汉字\n", "中文€", "\x80", "小𠂇\U0010ffff", "\U000e0061文",
        "\x80\x80\ue78d中", "中\n🧡文", "，。！？$Id$\n",
    ]],
]


def chinese_bytes(npm, env):
    holes = [*range(0xe78d, 0xe797), 0xe816, 0xe817, 0xe818, 0xe81e, 0xe826, 0xe82b, 0xe82c, 0xe831,
             0xe832, 0xe83b, 0xe843, 0xe854, 0xe855, 0xe864]
    short = [0x20087, 0x20089, 0x200cc, 0x215d7, 0x2298f, 0x241fe]
    extra = [0x7f, 0x80, 0xff, 0x100, 0xd7ff, 0xe000, 0xffff, 0x10000, 0xe0000, 0xe007f, 0xe0080]
    controls = ["GB-18030", "GB_2312", "GB-2312", "BIG_5", "WINDOWS-950", "HZ"]
    chars = sorted({c + d for c in short for d in (-1, 0, 1)} | set(holes) | set(extra))
    bodies = [*CHINESE_BODIES, b"A\xed\xa0\x80", b"\xf0\x90\x80", b"\xc0\x80\n",
              *(("中" + chr(c) + "\n文").encode() for c in chars)]
    checkout_encoding_bytes(npm, env, "Chinese", [([*CHINESE, *controls], bodies)])


JAPANESE_KOREAN = [
    "SJIS", "Shift-JIS", "Shift_JIS", "CSSHIFTJIS", "MS_KANJI",
    "CP932", "MS932", "SJIS-OPEN", "SJIS-WIN", "windows-31j",
    "EUC-JP", "EUCJP", "CSEUCPKDFMTJAPANESE", "UJIS",
    "EUC-JP-MS", "EUCJP-MS", "EUCJP-OPEN", "EUCJP-WIN",
    "EUC-KR", "EUCKR", "CSEUCKR", "CP949", "MSCP949", "uhc", "JOHAB", "MSCP1361", "CP1361",
    "IBM932", "IBM-932", "CSIBM932", "IBM943", "IBM-943", "CSIBM943",
]
JAPANESE_KOREAN_BODIES = [
    b"", b"bad\xff\n", b"\0\n$Id$", b"\x1a\x1c\x7f", *[s.encode() for s in [
        "日本語\n$Id$\n", "円¥\\", "㈱ｶ髙①", "～〜", "˘", "˘˘˘あ\n", "漢🧡字",
        "한국어\r\n", "한\\국", "갂값힣", "한₩", "\U000e0001漢",
    ]],
]


def japanese_korean_bytes(npm, env):
    controls = ["SHIFTJIS", "MS-KANJI", "SJIS-MS", "WINDOWS-932", "X-EUC-JP", "EUC_KR",
                "KSC5601", "MS949", "WINDOWS-949", "KOREAN", "KS_C_5601-1987"]
    values = ["$Id$\n" + s + "\n" for s in [
        "ꥠ", "㍻", "￦", "¥", "ⅰ", "˘", "¡", "Γειά", "ｶﾞ", "が", "か\u3099", "한", "한글",
        "髙", "①", "℃", "Ａ１", "—", "―", "〓", "\\", "\x1a", "\x7f", "\x1c", "€", "\ufeff",
    ]]
    controls_raw = [bytes([i]) for i in range(128)]
    checkout_encoding_bytes(npm, env, "Japanese and Korean", [
        ([*JAPANESE_KOREAN, *controls], [*JAPANESE_KOREAN_BODIES, *(s.encode() for s in values)]),
        (["IBM932", "IBM943", "JOHAB"], controls_raw),
    ])


DESKTOP = [
    "CP1250 WINDOWS-1250 MS-EE", "CP1251 WINDOWS-1251 MS-CYRL", "CP1253 WINDOWS-1253 MS-GREEK",
    "CP1254 WINDOWS-1254 MS-TURK", "CP1255 WINDOWS-1255 MS-HEBR", "CP1256 WINDOWS-1256 MS-ARAB",
    "CP1257 WINDOWS-1257", "CP1258 WINDOWS-1258", "CP874 WINDOWS-874",
    "TIS620 TIS-620 TIS620-0 TIS620.2529-1 TIS620.2533-0",
    "KOI8-R KOI8R CSKOI8R", "KOI8-U KOI8U", "KOI8-RU", "KOI8-T", "KOI8 KOI-8",
    "MACINTOSH MAC CSMACINTOSH", "MAC-CYRILLIC MACCYRILLIC MACUK MACUKRAINIAN MAC-UK",
    "MS-MAC-CYRILLIC MSMACCYRILLIC", "MAC-IS MACIS", "MAC-CENTRALEUROPE", "MAC-SAMI",
    "CP437 IBM437 437 CSPC8CODEPAGE437", "CP850 IBM850 CSPC850MULTILINGUAL 850", "CP866 IBM866 866 CSIBM866",
    "ASCII US-ASCII ANSI_X3.4-1968 ANSI_X3.4-1986 ANSI_X3.4 CP367 CSASCII IBM367 ISO-IR-6 ISO646-US US",
]
DESKTOP_BODIES = [
    b"", b"\0\xff\n", b"$Id$\n", *[s.encode() for s in [
        "$Id$\nŁ", "Яє", "αΩ", "İğ", "ש\uFB2C", "ع", "Ā", "ấ", "\u0e01\n",
        "Ця", "é", "€", "é🧡", "x\U000e0001\n", "ÆØ", "│─┌", "Å\n", "Ґ\r\n",
    ]],
]


def desktop_bytes(npm, env):
    controls = ["CP-1251", "WINDOWS1250", "CP-866", "MAC-ROMAN", "US_ASCII", "KOI_8", "WIN1258"]
    bodies = [*DESKTOP_BODIES, *[s.encode() for s in [
        "Łódź\n", "АБВ", "ı", "גּ", "\uFB2D", "اَلْعَرَبِيَّةُ", "س", "ا", "Ã", "a\u0301",
        "Ț", "₫", "Привет", "Ї", "ў", "Ё", "№", "₴", "ẞ", "ß", "©", "é€", "\x81", "\ufeff",
    ]]]
    checkout_encoding_bytes(npm, env, "desktop", [
        (" ".join(DESKTOP).split() + controls, bodies),
        (["CP1255", "CP1258"], [chr(cp).encode() for cp in [*range(0xfb1d, 0xfb50), *range(0x1ea0, 0x1efa)]]),
    ])


ISO_PAGES = [
    "ISO-8859-2 ISO8859-2 ISO88592 ISO_8859-2 ISO_8859-2:1987 ISO-IR-101 LATIN2 L2 CSISOLATIN2",
    "ISO-8859-3 ISO8859-3 ISO88593 ISO_8859-3 ISO_8859-3:1988 ISO-IR-109 LATIN3 L3 CSISOLATIN3",
    "ISO-8859-4 ISO8859-4 ISO88594 ISO_8859-4 ISO_8859-4:1988 ISO-IR-110 LATIN4 L4 CSISOLATIN4",
    "ISO-8859-5 ISO8859-5 ISO88595 ISO_8859-5 ISO_8859-5:1988 ISO-IR-144 CYRILLIC CSISOLATINCYRILLIC",
    "ISO-8859-6 ISO8859-6 ISO88596 ISO_8859-6 ISO_8859-6:1987 ISO-IR-127 ECMA-114 ASMO-708 ARABIC CSISOLATINARABIC",
    "ISO-8859-7 ISO8859-7 ISO88597 ISO_8859-7 ISO_8859-7:1987 ISO_8859-7:2003 ISO-IR-126 ECMA-118 ELOT_928 GREEK GREEK8 CSISOLATINGREEK",
    "ISO-8859-8 ISO8859-8 ISO88598 ISO_8859-8 ISO_8859-8:1988 ISO-IR-138 HEBREW CSISOLATINHEBREW",
    "ISO-8859-9 ISO8859-9 ISO88599 ISO_8859-9 ISO_8859-9:1989 ISO-IR-148 LATIN5 L5 CSISOLATIN5",
    "ISO-8859-10 ISO8859-10 ISO885910 ISO_8859-10 ISO_8859-10:1992 ISO-IR-157 LATIN6 L6 CSISOLATIN6",
    "ISO-8859-11 ISO8859-11 ISO885911",
    "ISO-8859-13 ISO8859-13 ISO885913 LATIN7 L7 ISO-IR-179",
    "ISO-8859-14 ISO8859-14 ISO885914 ISO_8859-14 ISO_8859-14:1998 ISO-IR-199 LATIN8 L8 ISO-CELTIC",
    "ISO-8859-16 ISO8859-16 ISO885916 ISO_8859-16 ISO_8859-16:2001 ISO-IR-226 LATIN10 L10",
    "ISO-8859-9E ISO8859-9E ISO88599E ISO_8859-9E",
]
ISO_BODIES = [
    b"", b"bad\xff", b"\0\n$Id$", *[s.encode() for s in [
        "Ł\n", "Ħ", "ĸ", "Я", "\u0639", "α", "\u05e9", "İ", "Ə", "ŧ", "ก", "Ā", "Ẁ",
        "Ț", "$Id$\n€", "\U000e0001\n", "Ł🧡", "\x80\x9f",
    ]],
]


def iso_bytes(npm, env):
    controls = ["ISO_8859-11", "ISO_8859-13", "ISO-8859-12", "ISO-8859_2", "ISO8859_2", "L9", "LATIN0"]
    bodies = [*ISO_BODIES, *[s.encode() for s in [
        "Ą", "ģ", "ğ", "Ċ", "Ђ", "ԁ", "΅", "ΑΩ", "Ṫ", "א", "ص", "¤", "§", "€", "₯", "\ufffd",
    ]]]
    names = " ".join(ISO_PAGES).split() + controls
    checkout_encoding_bytes(npm, env, "ISO-8859", [(names[:60], bodies), (names[60:], bodies)])


UCS_NAMES = [
    "CSUCS4", "CSUNICODE", "UNICODE", "UNICODELITTLE", "UNICODEBIG", "10646-1:1993",
    "10646-1:1993/UCS4", "ISO-10646", "ISO-10646/UCS2", "ISO-10646/UCS4",
]
TAG = chr(0xe0061)
TAG_BODIES = [
    b"", b"bad\xff", b"\0\n$Id$", *[s.encode() for s in [
        "A" + TAG + "B", "é" + TAG + "é", "€" + TAG, "中" + TAG, TAG, TAG + "🧡",
        TAG + "\n$Id$", "🧡" + TAG + "€", "é\n", "A", "AB", "A\ufeffB", TAG * 2,
    ]],
]


def legacy_tags(npm, env):
    bodies = [*TAG_BODIES, b"\xc0\x80", b"a\xed\xa0\x80", b"\xf4\x90\x80\x80",
              *[("A" + chr(c) + "B\n").encode() for c in [0xdffff, 0xe0000, 0xe0001, 0xe007f, 0xe0080, 0x10ffff]]]
    controls = ["ISO-10646/UTF8", "ISO-10646/UTF-8", "UNICODE-LE", "UCS-2-INTERNAL", "UCS-4-INTERNAL"]
    tags = [("é" + chr(cp) + "A").encode() for cp in range(0xdffff, 0xe0081)]
    checkout_encoding_bytes(npm, env, "legacy tags", [
        ([*LEGACY, *WIDE, *UCS_NAMES, *controls], bodies),
        (["ISO-8859-1", "ISO-8859-15", "CP1252", "UCS-2LE", "UCS-2BE", "UNICODE", "UCS-4BE"], tags),
    ])


UCS4_NAMES = [
    "UCS4", "UCS-4", "UCS-4BE", "UCS-4LE", "CSUCS4", "ISO-10646",
    "ISO-10646/UCS4", "10646-1:1993", "10646-1:1993/UCS4",
]
UCS4_BODIES = [bytes.fromhex(s) for s in (
    "", "00", "c080", "ed9fbf", "eda080", "efbfbe", "f08fbfbf", "f48fbfbf", "f4908080", "f7bfbfbf",
    "f887bfbfbf", "f888808080", "fbbfbfbfbf", "fc83bfbfbfbf", "fc8480808080", "fdbfbfbfbfbf",
    "fe808080808080", "f4908080ff41", "41f4908080", "f490808041", "f4908080edbfbf",
)] + [b"$Id$\n\xf4\x90\x80\x80\n"]


def ucs4_bytes(npm, env):
    varied = [bytes([i]) for i in range(256)]
    for source in [*UCS4_BODIES, b"\xc2\x80", b"\xe0\xa0\x80", b"\xf0\x90\x80\x80"]:
        for j in range(1, len(source)):
            varied.extend([source[:j], source[:j] + b"\x7f" + source[j+1:], source[:j] + b"\xc0" + source[j+1:]])
    cases = [*UCS4_NAMES, "UTF-32", "UTF-32BE", "UTF-32LE", "UCS-2", "UNICODE", "UTF-16", "GB18030"]
    checkout_encoding_bytes(npm, env, "UCS-4", [
        (cases, UCS4_BODIES),
        (["UCS-4LE", "UCS-4BE", "UTF-32BE"], list(dict.fromkeys(varied))),
    ])


def encoding_cli(npm, env, binary, isolated_env, extra=None):
    totals = []
    with tempfile.TemporaryDirectory(dir=npm.parent) as temp:
        base = Path(temp)
        for i, flags in enumerate(ENCODING_OPTIONS):
            # checkout-index also reads worktree rules. Start every case
            # from an empty worktree, like a fresh clone.
            repo = base / f"repository-{i}"
            repo.mkdir()
            git(repo, env, "init", "-q", "-b", "main", "--template=")
            rules = []
            files = {"package.json": b'{"name":"wide","version":"1.0.0"}\n'}
            bodies = [b"", b"$Id$\nline2\r\n", "中文🧡é\n".encode(), b"\0\n$Id$",
                      b"$I$Id$\n", b"\xef\xbb\xbf", b"bad\xff\n"]
            group = "encoding"
            encodings = [*WIDE, *LEGACY, "UTF8", "set", "unset", "unspecified", "unknown"]
            if extra is not None:
                group, encodings, bodies = extra
            for j, encoding in enumerate(encodings):
                rules.append(f"enc{j}/** working-tree-encoding={encoding}{flags}\n")
                for k, body in enumerate(bodies):
                    files[f"enc{j}/{k}.txt"] = body
            rules.append("plain/** -working-tree-encoding ident\n")
            files["plain/one.txt"] = b"$I$Id$\n"
            files[".gitattributes"] = "".join(rules).encode()
            # Store UTF-8 blob bytes verbatim, then inspect the worktree Git produced.
            ids = {data: git(repo, env, "hash-object", "-w", "--stdin", data=data).decode().strip()
                   for data in set(files.values())}
            idx = b"".join(f"100644 {ids[data]}\t{path}\0".encode() for path, data in files.items())
            git(repo, env, "update-index", "-z", "--index-info", data=idx)
            git(repo, env, "commit", "-qm", str(i))
            git(repo, env, "checkout-index", "--force", "--all")
            before = snapshot(repo)
            expected = {path: (repo / path).read_bytes() for path in files}
            sha = git(repo, env, "rev-parse", "HEAD").decode().strip()
            for action in ["pack", "install"]:
                key = f"attribute-{group}-{action}-{i}"
                url = "git+" + repo.as_uri() + "#" + sha
                cmd = f"{action} {url} --allow-git=all --json --ignore-scripts --no-progress"

                def run(lean, drain):
                    label = key + ("-drain" if drain else "")
                    result, requests = execute(npm, binary, isolated_env, None, None, "file", base / "fixture",
                                               label, cmd, lean, drain=drain)
                    if requests or result[0] != 0:
                        raise AssertionError((key, lean, drain, requests, result[:3]))
                    if action == "pack":
                        data = result[3]["project/wide-1.0.0.tgz"][2]
                        with tarfile.open(fileobj=io.BytesIO(data), mode="r:gz") as archive:
                            if sorted(archive.getnames()) != sorted("package/" + path for path in expected):
                                raise AssertionError((key, lean, drain, archive.getnames()))
                            actual = {path: archive.extractfile("package/" + path).read() for path in expected}
                    else:
                        actual = {path: result[3]["project/node_modules/wide/" + path][2] for path in expected}
                    for path, body in expected.items():
                        if actual[path] != body:
                            raise AssertionError((key, lean, drain, path, body, actual[path]))
                    if snapshot(repo) != before:
                        raise AssertionError((key, lean, drain, "source changed"))
                    return result

                raw, js, vnpm = run(False, False), run(False, True), run(True, False)
                totals.append(assert_cleanup_boundary(key, raw, js))
                if js != vnpm:
                    raise AssertionError((key, js[:3], vnpm[:3], sorted(js[3].keys() ^ vnpm[3].keys())))
    print(f"Git {group}: {len(totals)} archive and installed tree pairs match. "
          f"Separate upstream temporary file counts: {totals}")


def check_git_attributes(npm, env, binary, isolated_env):
    check_bytes(npm, env)
    verify_cli(npm, env, binary, isolated_env)
    pinned_cases(npm, env, binary, isolated_env)
    check_ident(npm, env)
    check_ident_cli(npm, env, binary, isolated_env)
    verify_literal(npm, env, binary, isolated_env)
    check_encoding(npm, env)
    legacy_bytes(npm, env)
    encoding_cli(npm, env, binary, isolated_env)
    chinese_bytes(npm, env)
    encoding_cli(npm, env, binary, isolated_env, ("chinese", CHINESE, CHINESE_BODIES))
    japanese_korean_bytes(npm, env)
    encoding_cli(npm, env, binary, isolated_env, ("jp-kr", JAPANESE_KOREAN, JAPANESE_KOREAN_BODIES))
    desktop_bytes(npm, env)
    encoding_cli(npm, env, binary, isolated_env, ("desktop", [s.split()[0] for s in DESKTOP], DESKTOP_BODIES))
    iso_bytes(npm, env)
    encoding_cli(npm, env, binary, isolated_env, ("iso", [s.split()[0] for s in ISO_PAGES], ISO_BODIES))
    legacy_tags(npm, env)
    encoding_cli(npm, env, binary, isolated_env, ("tags", [*LEGACY, *UCS_NAMES], TAG_BODIES))
    ucs4_bytes(npm, env)
    encoding_cli(npm, env, binary, isolated_env, ("ucs4", [*UCS4_NAMES, "UTF-32BE"], UCS4_BODIES))
