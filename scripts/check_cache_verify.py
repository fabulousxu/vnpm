"""Command-side cache mutations. Preserve raw observations and validate live clocks."""

from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import tempfile
import time

from check_cache_cli import npx_files, populated
from check_cli import Case, check_cases, fixture, snapshot, worker_count
from test_ports import guard


def static_cases(files, dirs):
    for cmd in ["clean", "clean --json", "clean --silent", "clean --force", "rm --force --dry-run",
                "clear --force", "rm absent", "rm remove", "rm absent other:key", "rm xx --json",
                "rm bad --silent", "rm bad --color=always"]:
        yield Case("cache " + cmd, files=files, dirs=dirs)
    for cmd in ["rm", "rm --force", "npx rm", "npx rm --force", "npx rm unknown", "npx rm --force --dry-run"]:
        yield Case("cache " + cmd)
    for cmd in ["rm", "rm --force", "rm --force --dry-run", "rm def", "rm de", "rm def no", "rm f ed",
                "rm 12 2 def2 2", "rm def def", "rm def2 def abc --json", "rm def --dry-run",
                "rm ac", "rm --dry-run f", "rm ../", "rm abc --json", "rm nondir", "rm missing --silent"]:
        yield Case("cache npx " + cmd, files=npx_files())
    yield Case("cache npx rm def", files={**npx_files(), "sentinel/data": "untouched"},
               links={"cache/_npx/def/node_modules/d": "../../../../sentinel"})
    yield Case("cache clean --force", files={**files, "sentinel/data": "untouched"}, dirs=dirs,
               links={"cache/_cacache/tmp/sub": "../../../sentinel"})


def mutation_cases(files, dirs):
    yield Case("cache verify")
    yield Case("cache check --json", env={"npm_config_cache": "{BASE}/home/.npm"})
    for cmd in ["verify", "check", "verify --color=always", "verify foo", "verify --json", "verify --silent"]:
        yield Case("cache " + cmd, files={**files, "cache/_cacache/tmp/old": "trash"}, dirs=dirs)
    reg = "make-fetch-happen:request-cache:https://registry.npmjs.org/"
    a = reg + "a"
    b = reg + "b"
    for cmd in ["rm other:key", "clean other:key other:key", "clear other:key missing",
                "rm other:key --dry-run", "rm " + a + " " + b, "rm " + reg + "a.b " + reg + "aXb",
                "clean " + b + " missing other:key", "clean " + a + " --json"]:
        yield Case("cache " + cmd, files=files, dirs=dirs)
    broken = dict(files)
    for key, value in files.items():
        if "/content-v2/" in key:
            if value in ("v1", "{}"):
                del broken[key]
            elif value in ("v2", "bad json", "pre"):
                broken[key] += "corruption"
        if "/index-v5/" in key and '"key":"other:key"' in value:
            broken[key] = value + value + '\ninvalid\t{"key":"other:key","integrity":null}'
    yield Case("cache verify", files=broken, dirs=dirs)
    yield Case("cache check --json", files=broken, dirs=dirs)
    yield Case("cache rm " + a + " other:key", files=broken, dirs=dirs)
    yield Case("cache rm " + reg + "a.b", files=broken, dirs=dirs)
    yield Case("cache clean other:key", files=broken, dirs=dirs)


def validated(ms, start, end):
    if not start <= ms <= end:
        raise AssertionError(f"timestamp {ms} outside process interval [{start}, {end}]")
    return b"<time>"


def elapsed(stdout, start, end):
    match = re.search(rb"\nFinished in (\d+(?:\.\d{1,3})?)s\n\Z", stdout)
    if not match:
        raise AssertionError(stdout)
    seconds = match[1].decode()
    ms = round(float(seconds) * 1000)
    if ms < 0 or ms > end - start or f"{ms/1000:g}" != seconds:
        raise AssertionError((seconds, start, end))
    return stdout[:match.start(1)] + b"<elapsed>" + stdout[match.end(1):]


def validate_marker(files, start, end, raw):
    [marker] = [k for k in files if k.endswith("/_cacache/_lastverified")]
    kind, mode, value = files[marker]
    (raw / "_lastverified").write_bytes(value)
    if not value.isdigit():
        raise AssertionError(value)
    files[marker] = kind, mode, validated(int(value), start, end)


def observe(case, root, executable, isolated_env, raw):
    root.mkdir()
    cwd, env = fixture(case, root, isolated_env)
    original = snapshot(root)
    start = time.time_ns() // 1_000_000
    run = subprocess.run([*executable, *shlex.split(case.args)], cwd=cwd, env=env,
                         capture_output=True, timeout=40)
    end = time.time_ns() // 1_000_000
    raw.mkdir(parents=True, exist_ok=True)
    (raw / "stdout").write_bytes(run.stdout)
    (raw / "stderr").write_bytes(run.stderr)
    (raw / "interval").write_text(f"{start} {end}\n")
    stdout = run.stdout
    files = snapshot(root)
    if run.returncode != 0:
        raise AssertionError((case.args, run.returncode, run.stdout, run.stderr))
    followup = None
    if shlex.split(case.args)[1] in ("verify", "check"):
        stdout = elapsed(stdout, start, end)
        validate_marker(files, start, end, raw)
    else:
        appended = {}
        for name, item in list(files.items()):
            if "/index-v5/" not in name or item[0] != "file" or original.get(name) == item:
                continue
            (raw / Path(name).name).write_bytes(item[-1])
            old = original[name][-1]
            if not item[-1].startswith(old + b"\n"):
                raise AssertionError("index was not appended")
            checksum, row = item[-1][len(old)+1:].split(b"\t")
            if checksum != hashlib.sha1(row).hexdigest().encode():
                raise AssertionError("invalid index checksum")
            tombstone = json.loads(row)
            if list(tombstone) != ["key", "integrity", "time"] or tombstone["integrity"] is not None:
                raise AssertionError(row)
            stamp = tombstone["time"]
            if type(stamp) is not int or not row.endswith(b'"time":%d}' % stamp):
                raise AssertionError(row)
            files[name] = (*item[:-1], old + b"\n<checksum>\t" + row[:-len(str(stamp))-1] +
                           validated(stamp, start, end) + b"}")
            appended[name] = item
        if case.args.endswith("/aXb"):
            start = time.time_ns() // 1_000_000
            child = subprocess.run([*executable, "cache", "verify"], cwd=cwd, env=env,
                                   capture_output=True, timeout=40)
            end = time.time_ns() // 1_000_000
            (raw / "verify.stdout").write_bytes(child.stdout)
            (raw / "verify.stderr").write_bytes(child.stderr)
            if child.returncode or b"\nMissing content: 1\n" not in child.stdout:
                raise AssertionError(("shared content", child.stdout, child.stderr))
            final = snapshot(root)
            validate_marker(final, start, end, raw)
            for name, prior in appended.items():
                if final[name] != prior:
                    raise AssertionError("tombstone changed during verification")
                final[name] = files[name]
            followup = child.returncode, elapsed(child.stdout, start, end), child.stderr, final
    shutil.rmtree(root)
    return run.returncode, stdout, run.stderr, followup, files


def check_selected_removal(npm, binary, isolated_env):
    """Remove two of three entries in the same tree after a dry run."""
    keys = ["123removeme", "456removeme", "999keep"]
    data = {}
    for key, name in zip(keys, ["removable-package", "another-removable-package", "keep-package"], strict=True):
        pkg = {"name": name, "_npx": {"packages": [name + "@1.0.0"]}}
        data[f"cache/_npx/{key}/package.json"] = json.dumps(pkg)
    observations = []
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        root = Path(tmp) / "fixture"
        for tool in [["node", "--no-global-search-paths", npm / "bin/npm-cli.js"], [binary]]:
            root.mkdir()
            cwd, env = fixture(Case("", files=data), root, isolated_env)
            initial = snapshot(root)
            steps = []
            for flags in [["--dry-run"], []]:
                cmd = [*tool, "cache", "npx", "rm", *keys[:2], *flags]
                proc = subprocess.run(guard([], cmd), cwd=cwd, env=env, capture_output=True, timeout=40)
                state = snapshot(root)
                removed = () if flags else tuple("cache/_npx/" + key for key in keys[:2])
                expected = {k: v for k, v in initial.items() if not k.startswith(removed)}
                if proc.returncode or state != expected:
                    raise AssertionError(("selected npx removal", cmd, proc, state, expected))
                steps.append((proc.returncode, proc.stdout, proc.stderr, state))
            observations.append(steps)
            shutil.rmtree(root)
    if observations[0] != observations[1]:
        raise AssertionError(("selected npx removal", observations))
    print("Cache npx rm: dry run and removal of two selected entries match.")


def check_mutations(npm, env, binary, isolated_env):
    files, dirs = populated(npm, env)
    check_cases("Cache clean / npx rm", list(static_cases(files, dirs)), npm, binary, isolated_env)
    raw = Path(__file__).resolve().parents[1] / ".lake/build/cache-raw"

    def compare(item):
        i, case = item
        with tempfile.TemporaryDirectory(dir=npm.parent) as d:
            root = Path(d) / "fixture"
            cli = ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]
            a = observe(case, root, cli, isolated_env, raw / f"{i}-npm")
            b = observe(case, root, [binary], isolated_env, raw / f"{i}-vnpm")
            if a != b:
                diff = [k for k in a[-1].keys() | b[-1].keys() if a[-1].get(k) != b[-1].get(k)]
                raise AssertionError((case.args, a[:3], b[:3], diff[:3], raw))

    samples = list(mutation_cases(files, dirs))
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(samples)))
    print(f"Cache mutations: {len(samples)} CLI cases and post-removal verify match (time, checksum, streams, files).")
    check_selected_removal(npm, binary, isolated_env)
