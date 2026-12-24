"""Measure isolated Linux CLI processes. Keep original streams, times and memory samples."""

import argparse
import base64
import ctypes
import hashlib
import json
import mmap
import os
from pathlib import Path
import platform
import shutil
import signal
from statistics import median
import subprocess
import tempfile
import time

from benchmark_order import check_order, ordered
from check_archive import package_bytes
from check_cli import Case, fixture, snapshot
from check_fetch import normalize_cache
from check_reify import install, pair
from package_release import isolate
from reference import BIN, ROOT, REVISION, SOURCE, export_reference, isolated_env


def large_install():
    # Original manifests, never execute scripts or request these remote packages.
    base = "smoke-tests/test/fixtures/large-install/"
    files = {}
    for name in ("package.json", "package-lock.json"):
        files["project/"+name] = subprocess.check_output(
            ["git", "--no-optional-locks", "-C", SOURCE, "show", REVISION+":"+base+name])
    manifest = json.loads(files["project/package-lock.json"])
    packages = manifest["packages"]
    if len(packages) != 1307:
        raise ValueError("unexpected number of slots in the pinned smoke fixture")
    disk = dict(files)
    for loc, record in packages.items():
        if not loc:
            continue
        if not loc.startswith("node_modules/") or ".." in loc.split("/"):
            raise ValueError(loc)
        name = loc.rsplit("node_modules/",1)[1]
        disk["project/"+loc+"/package.json"] = json.dumps({"name":name,**record})
    return files, disk


def local_ci(count):
    deps = {}
    pkg = {"name":"root", "version":"1.0.0", "dependencies":deps}
    entries = {"":pkg}
    files = {"project/node_modules/discard/package.json":"{}"}
    for i in range(count):
        name = f"local-{i:03d}"
        dep = {"name":name, "version":"1.0.0"}
        path = "artifacts/"+name+".tgz"
        blob = package_bytes(dep, extra={"package/index.js":"module.exports="+str(i)+"\n"})
        files["project/"+path] = blob
        deps[name] = "file:"+path
        integrity = "sha512-"+base64.b64encode(hashlib.sha512(blob).digest()).decode("ascii")
        entries["node_modules/"+name] = {"version":"1.0.0","resolved":deps[name],"integrity":integrity}
    lock = {"name":"root","version":"1.0.0","lockfileVersion":3,"requires":True,"packages":entries}
    files["project/package.json"] = json.dumps(pkg)
    files["project/package-lock.json"] = json.dumps(lock)
    return files


def workloads():
    locked, disk = large_install()
    return {
        "version": Case(["--version"]),
        "prefix": Case(["prefix"]),
        "lock": Case(["ls","--all","--json","--package-lock-only"],files=locked),
        "tree": Case(["ls","--all","--json"],files=disk),
        "ci": Case(["ci","--no-fund","--ignore-scripts","--no-audit","--json"],
                   files=local_ci(128),env={"UV_THREADPOOL_SIZE":"1"}),
    }


def verify(label, a, b):
    if a != b or a[0] or not a[1] or a[2]:
        raise AssertionError((label, a[0], b[0], a[1][:200], b[1][:200], a[2][:200], b[2][:200],
            [k for k in a[3].keys()|b[3].keys() if a[3].get(k)!=b[3].get(k)][:10]))
    if label in ("lock","tree"):
        result = json.loads(a[1])
        if result["name"] != "@npmcli/smoke-tests-max-listeners" or len(result["dependencies"]) < 100:
            raise AssertionError("unexpected ls result")
    if label == "ci":
        assert len(json.loads(a[1])["add"]) == 128
        assert "project/node_modules/discard/package.json" not in b[3]
        for i in range(128):
            assert b[3][f"project/node_modules/local-{i:03d}/index.js"][2] == (
                f"module.exports={i}\n".encode())


def check_local_install(npm, binary, isolated_env, command, count):
    data = local_ci(count)
    if command == "install":
        del data["project/package-lock.json"]
    case = install(command+" --no-fund", data)
    label = f"size-{command}-{count}"
    a,b = pair(npm,binary,isolated_env,case,label)
    verify(label,a,b)
    verify_local_result(b, count)


def verify_local_result(b, count):
    report = json.loads(b[1])
    assert len(report["add"]) == count
    assert "project/node_modules/discard/package.json" not in b[3]
    assert "project/package-lock.json" in b[3]
    assert "project/node_modules/.package-lock.json" in b[3]
    for i in range(count):
        base = f"project/node_modules/local-{i:03d}/"
        assert b[3][base+"index.js"][2] == f"module.exports={i}\n".encode()
        pkg = json.loads(b[3][base+"package.json"][2])
        assert pkg == {"name":f"local-{i:03d}", "version":"1.0.0"}


def check_workloads(npm, binary, isolated_env):
    check_order()
    # Default gate includes the full comparisons, without hardware thresholds.
    for name,case in workloads().items():
        if name in ("tree","lock","ci"):
            a,b = pair(npm,binary,isolated_env,case,"performance-"+name)
            verify(name,a,b)
    for count in (1,32,256):
        a,b = pair(npm,binary,isolated_env,install("ci --no-fund",local_ci(count)),f"size-{count}")
        if a != b or a[0] or len(json.loads(a[1])["add"]) != count:
            raise AssertionError((count,a[0],b[0]))
    check_local_install(npm, binary, isolated_env, "ci", 1306)
    check_local_install(npm, binary, isolated_env, "install", 1306)
    print("Performance fixtures: two 1306-dependency ls queries, five local ci sizes, "
          "and 1306 local archives installed without a lock match.")


def measured_installs():
    """Use the same 1306 tarballs in both variants. Only install drops the lock."""
    locked = local_ci(1306)
    unlocked = locked.copy()
    del unlocked["project/package-lock.json"]
    settings = {"UV_THREADPOOL_SIZE":"1"}
    flags = ["--no-fund","--ignore-scripts","--no-audit","--json"]
    return {
        "ci-1306": Case(["ci",*flags],files=locked,env=settings),
        "install-1306": Case(["install",*flags],files=unlocked,
                             env={**settings, "NODE_OPTIONS":"--max-old-space-size=500"}),
    }


def private_cold(root, files):
    """Only evict private, single-link copies and verify non-residency with mincore."""
    libc = ctypes.CDLL(None, use_errno=True)
    pages = 0
    for path in files:
        if (not path.resolve().is_relative_to(root) or path.is_symlink() or
                not path.is_file() or path.stat().st_nlink != 1):
            raise ValueError(f"not a private copy: {path}")
        if not path.stat().st_size:
            continue
        with path.open("rb") as f:
            os.fsync(f.fileno())
            os.posix_fadvise(f.fileno(),0,0,os.POSIX_FADV_DONTNEED)
            with mmap.mmap(f.fileno(),0,access=mmap.ACCESS_COPY) as memory:
                n = (len(memory)+mmap.PAGESIZE-1)//mmap.PAGESIZE
                vec = (ctypes.c_ubyte*n)()
                if libc.mincore(ctypes.byref(ctypes.c_char.from_buffer(memory)),
                                ctypes.c_size_t(len(memory)),vec):
                    raise OSError(ctypes.get_errno(),"mincore failed")
                if any(v&1 for v in vec):
                    raise RuntimeError(f"private file still resident: {path}")
                pages += n
    return pages


def process(driver, argv, cwd, env, raw):
    raw.mkdir()
    stats = raw/"usage.json"
    start = time.time_ns()//1_000_000
    with subprocess.Popen([driver,stats,*argv],cwd=cwd,env=env,stdin=subprocess.DEVNULL,
                          stdout=subprocess.PIPE,stderr=subprocess.PIPE,start_new_session=True) as p:
        try:
            out,err = p.communicate(timeout=180)
        except subprocess.TimeoutExpired:
            os.killpg(p.pid,signal.SIGKILL)
            p.wait()
            raise
        end = time.time_ns()//1_000_000
    (raw/"stdout").write_bytes(out)
    (raw/"stderr").write_bytes(err)
    if p.returncode:
        raise RuntimeError((p.returncode,raw,err[:256]))
    usage = json.loads(stats.read_bytes())
    files = normalize_cache(snapshot(cwd.parent),raw/"cache",start,end,pacote=True)
    return usage, (usage["status"],out,err,files)


def measure(base, raw, samples, previous=None):
    cases = workloads()
    cases.update(measured_installs())
    tasks = [(name, True) for name in ("version","prefix")]+[(name, False) for name in cases]
    measure_tasks(base, raw, samples, previous, cases, tasks)


def measure_tasks(base, raw, samples, previous, cases, tasks, *, compare=verify, capture=None):
    driver = base/"measure"
    subprocess.run(["/usr/bin/cc","-std=c11","-Wall","-Wextra","-Werror","-O2",
                    ROOT/"scripts/measure.c","-o",driver],check=True,cwd=base)
    app = base/"npm"
    export_reference(app)
    # Never evict objects in the source or a shared runtime installation.
    node = base/"node"
    shutil.copy2(Path(shutil.which("node")).resolve(),node)
    native = app/"bin/vnpm"
    shutil.copy2(BIN/"vnpm",native)
    if previous is not None:
        prior = app/"bin/previous"
        shutil.copy2(previous,prior)
    images = [node, *[p for p in app.rglob("*") if not p.is_symlink() and p.is_file()]]
    entries = {"npm":[node, "--no-global-search-paths", app/"bin/npm-cli.js"], "vnpm":[native]}
    metadata = {
        "upstream": REVISION, "node": subprocess.check_output([node,"-v"],env={}).decode().strip(),
        "node_sha256":hashlib.sha256(node.read_bytes()).hexdigest(),
        "native_sha256":hashlib.sha256(native.read_bytes()).hexdigest(),
        "os":platform.system(), "kernel":platform.release(), "machine":platform.machine(),
        "cpus":len(os.sched_getaffinity(0)), "sampleCount":samples,
    }
    if previous is not None:
        entries["previous"] = [prior]
        metadata["previous_sha256"] = hashlib.sha256(prior.read_bytes()).hexdigest()
    (raw/"environment.json").write_text(json.dumps(metadata,indent=2)+"\n")
    print(json.dumps(metadata),flush=True)
    root = base/"fixture"
    rows = []
    for name,cold in tasks:
        case = cases[name]
        label = ("cold-" if cold else "warm-")+name
        for i in range(0 if cold else -1,samples):
            order = ordered(list(entries),i)
            pair_results = {}
            for impl in order:
                root.mkdir()
                cwd, env = fixture(case,root,isolated_env)
                env["PATH"] = f"{base}:/usr/bin:/bin"
                pages = private_cold(base,images) if cold else 0
                dest = raw/f"{label}-{i}-{impl}"
                usage, result = process(driver, [*entries[impl],*case.args],cwd,env,dest)
                pair_results[impl] = result
                if capture is not None:
                    capture(dest, result)
                record = {"task":label, "index":i, "impl":impl,"evictedPages":pages,**usage}
                rows.append(record)
                with (raw/"results.jsonl").open("a") as f:
                    f.write(json.dumps(record)+"\n")
                shutil.rmtree(root)
            for impl in entries:
                if impl == "npm":
                    continue
                result = pair_results[impl]
                compare(name,pair_results["npm"],result)
                if name not in ("ci-1306", "install-1306"):
                    continue
                verify_local_result(result,1306)
                for field in ("project/package.json","project/package-lock.json"):
                    if field in case.files and result[3][field][2] != case.files[field].encode():
                        raise AssertionError((label, i, impl, field, "rewritten"))
        for impl in entries:
            data = [v for v in rows if v["task"]==label and v["impl"]==impl and v["index"]>=0]
            ms = [v["ns"]/1e6 for v in data]
            rss = [v["rssKiB"]/1024 for v in data]
            print(f"{label} {impl} n={len(data)} elapsed(ms) median={median(ms):.2f} "
                  f"min={min(ms):.2f} max={max(ms):.2f} "
                  f"rss(MiB) median={median(rss):.2f} max={max(rss):.2f}",flush=True)


def main(run=measure, description=__doc__):
    args = argparse.ArgumentParser(description=description)
    args.add_argument("--samples",type=int,default=9,help="measured samples per command and implementation")
    args.add_argument("--previous",type=Path,help="trusted locally built vnpm executable for a three-way run")
    options = args.parse_args()
    n = options.samples
    if n < 1:
        args.error("samples must be positive")
    isolate()
    subprocess.run(["lake","build","vnpm"],cwd=ROOT,check=True)
    parent = BIN.parent/"benchmark"
    if parent.resolve() != ROOT/".lake/build/benchmark":
        raise ValueError(f"unexpected build directory {parent}")
    parent.mkdir(exist_ok=True)
    raw = Path(tempfile.mkdtemp(dir=parent))
    print(f"Raw measurements: {raw}",flush=True)
    with tempfile.TemporaryDirectory(dir=BIN.parent,prefix="perf-") as tmp:
        run(Path(tmp),raw,n,options.previous)


if __name__ == "__main__":
    main()
