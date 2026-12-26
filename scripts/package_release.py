"""Build a private, offline Linux distribution using the pinned upstream Git objects."""

import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import socket
import subprocess
import sys
import tarfile
import tempfile
import tomllib

import sigstore_runtime as provider
from build_manual import verified_markdown
from reference import BIN, ROOT, REVISION, SOURCE, check_temp_root, export_reference
from upstream import build_docs, full_reference
from upstream_registry import require_loopback

EPOCH = 499162500  # Same timestamp as Vnpm.Archive.Writer.
GYP_VERSION = "13.0.0"
GYP_DIGEST = "bcb98495fdc47bc7af66a1c497a3a2fc86b5fb548b6e92f71a83474593871e80"
NATIVE = ("vnpm", "vnpx", "vnpm-prefix")
WORKSPACE_NATIVE = (*NATIVE, "vnpm-api", "vnpm-arborist")
WORKSPACES = {
    "arborist", "config", "libnpmaccess", "libnpmdiff", "libnpmexec", "libnpmfund",
    "libnpmorg", "libnpmpack", "libnpmpublish", "libnpmsearch", "libnpmteam", "libnpmversion",
}
DOCS = ("docs/content", "docs/output", "man")
TOOLS = {
    "npm", "npx", "npm-cli.js", "npx-cli.js", "npm.cmd", "npx.cmd", "npm.ps1", "npx.ps1",
    "launcher.cjs", "npm-shim.js", "npm-prefix.js", "node-gyp-bin/node-gyp", "node-gyp-bin/node-gyp.cmd",
}


def isolate():
    if [name for _, name in socket.if_nameindex()] != ["lo"]:
        shell = ROOT / "scripts/loopback.sh"
        os.execv("/bin/bash", ["bash", str(shell), sys.executable,
                                str(Path(sys.argv[0]).resolve()), *sys.argv[1:]])
    require_loopback()


def manifest(*, with_workspaces=False):
    package = json.loads((ROOT / "package.json").read_text())
    lake = tomllib.loads((ROOT / "lakefile.toml").read_text())
    if (package["name"] != "vnpm" or lake["name"] != package["name"] or
            package["version"] != lake["version"] or package["private"] is not True or
            package["bin"] != {"vnpm": "bin/npm-cli.js", "vnpx": "bin/npx-cli.js"}):
        raise ValueError("Inconsistent package metadata")
    if sys.platform != "linux" or platform.libc_ver()[0] != "glibc":
        raise RuntimeError("This distribution needs Linux and glibc")
    arch = {"x86_64": "x64", "aarch64": "arm64"}[platform.machine()]
    package.update(os=["linux"], cpu=[arch], libc=["glibc"],
                   files=["bin", "index.js", "lib", "docs", "man", "licenses", "inventory.json"],
                   dependencies={"node-gyp": GYP_VERSION}, bundleDependencies=["node-gyp"])
    if with_workspaces:
        package["bin"]["vnpm-arborist"] = "bin/vnpm-arborist"
        package["files"].append("workspaces")
    return package


def file_hash(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def copy(source, target, executable=False):
    if source.is_symlink() or not source.is_file() or source.resolve() != source:
        raise ValueError(f"Unexpected release input: {source}")
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.exists() or target.is_symlink():
        raise FileExistsError(target)
    shutil.copyfile(source, target)
    target.chmod(0o755 if executable else 0o644)


def files(root):
    if not root.is_dir() or root.resolve() != root:
        raise ValueError(f"expected a real package directory: {root}")
    for path in sorted(root.rglob("*")):
        if path.is_symlink() or not (path.is_dir() or path.is_file()):
            raise ValueError(f"unexpected non-regular file: {path}")
        if path.is_file():
            yield path.relative_to(root).as_posix(), path


def write_json(target, value):
    with target.open("x") as stream:
        json.dump(value, stream, indent=2)
        stream.write("\n")
    target.chmod(0o644)


def workspace_files():
    """Allow only adapter source files and their private package metadata."""
    root = ROOT / "workspaces"
    names = {entry.name for entry in root.iterdir() if entry.is_dir()}
    if names != WORKSPACES:
        raise ValueError(f"unexpected workspace inventory: {names ^ WORKSPACES}")
    for key, source in files(root):
        parts = Path(key).parts
        if len(parts) == 1 and source.suffix == ".cjs" and not key.startswith("."):
            if key == "runtime-root.cjs":
                source = ROOT / "scripts/js/workspace-root-installed.cjs"
        elif len(parts) == 2 and parts[1] == "package.json":
            manifest = json.loads(source.read_bytes())
            expected = f"@npmcli/{parts[0]}" if parts[0] in {"config", "arborist"} else parts[0]
            if (manifest["name"] != expected or manifest["main"] != "lib/index.js" or
                    manifest["private"] is not True):
                raise ValueError(f"unexpected workspace metadata: {key}")
        elif not (key == "config/catalog.json" or
                  (len(parts) >= 3 and parts[1] == "lib" and source.suffix == ".js" and
                   all(not part.startswith(".") and part != "node_modules" for part in parts))):
            raise ValueError(f"unexpected workspace file: {key}")
        yield key, source


def stage_workspaces(app, source, package):
    import api_runtime
    import arb_runtime
    import child_runtime
    import config_runtime
    import exec_runtime

    paths = dict(workspace_files())
    required = {"runtime-root.cjs", "config/catalog.json"}
    required.update(f"{name}/{file}" for name in WORKSPACES for file in ("package.json", "lib/index.js"))
    if required - paths.keys():
        raise ValueError(f"incomplete workspace set: {sorted(required - paths.keys())}")
    for key, path in paths.items():
        if key.endswith("/package.json") and json.loads(path.read_bytes())["version"] != package["version"]:
            raise ValueError(f"inconsistent workspace version: {key}")
        copy(path, app / "workspaces" / key)
    for runtime in (api_runtime, arb_runtime, child_runtime, config_runtime, exec_runtime):
        deployed = runtime.install(source, app)
        for key, path in files(deployed):
            executable = runtime is child_runtime and key == child_runtime.SHIM.as_posix()
            path.chmod(0o755 if executable else 0o644)


def stage(app, source, docs, *, package=None, with_workspaces=False):
    require_loopback()
    app.mkdir()
    if app.resolve() != app:
        raise ValueError(f"linked installation directory {app}")
    package = package if package is not None else manifest(with_workspaces=with_workspaces)
    write_json(app / "package.json", package)
    if with_workspaces:
        stage_workspaces(app, source, package)
    copy(ROOT / "index.js", app / "index.js")
    copy(ROOT / "lib/cli/exit-handler.js", app / "lib/cli/exit-handler.js")
    copy(ROOT / "lib/cli/validate-engines.js", app / "lib/cli/validate-engines.js")
    if {key for key, _ in files(ROOT / "bin")} != TOOLS:
        raise ValueError("review the launcher inventory")
    for key in sorted(TOOLS):
        path = ROOT / "bin" / key
        copy(path, app / "bin" / key, bool(path.stat().st_mode & 0o111))
    for name in (WORKSPACE_NATIVE if with_workspaces else NATIVE):
        target = app / "bin" / name
        copy(BIN / name, target, True)
        subprocess.run(["strip", "--strip-unneeded", target], check=True, timeout=60)
    markdown = verified_markdown(docs)
    for directory in DOCS:
        for path in sorted((docs / directory).glob("*/*")):
            dest = app / path.relative_to(docs)
            if directory == "docs/content":
                dest.parent.mkdir(parents=True, exist_ok=True)
                with dest.open("xb") as stream:
                    stream.write(markdown[path.relative_to(docs / directory).as_posix()])
                dest.chmod(0o644)
            else:
                copy(path, dest)
    toolchain = Path(subprocess.check_output(["lean", "--print-prefix"], cwd=ROOT, text=True).strip())
    for name in ("LICENSE", "LICENSES"):
        copy(toolchain / name, app / "licenses" / ("lean-" + name))
    for name in ("npm-LICENSE", "ci-info-LICENSE"):
        copy(ROOT / "docs" / name, app / "licenses" / name)
    provider.install(source, app)
    with tempfile.TemporaryDirectory(dir=app.parent) as tmp:
        dest = Path(tmp) / "node-gyp"
        count = provider.materialize(source, dest, "node-gyp", GYP_VERSION)
        if count != 20 or provider.digest(dest) != GYP_DIGEST:
            raise ValueError("unexpected node-gyp closure")
        (dest / "node_modules").rename(app / "node_modules")
        copy(dest / "inventory.json", app / "lib/vnpm-gyp.json")
    for name in ("node-gyp", "node-gyp.cmd"):
        relative = Path("node_modules/@npmcli/run-script/lib/node-gyp-bin") / name
        copy(source / relative, app / relative, name == "node-gyp")
    copy(source / "node_modules/@npmcli/run-script/LICENSE", app / "licenses/run-script-LICENSE")
    executables = {"node-gyp/bin/node-gyp.js", "semver/bin/semver.js", "nopt/bin/nopt.js",
                   "which/bin/which.js", "@npmcli/run-script/lib/node-gyp-bin/node-gyp"}
    for rel, path in files(app):
        if rel.startswith(("lib/vnpm-sigstore/", "node_modules/")):
            binary = rel.removeprefix("node_modules/") in executables
            path.chmod(0o755 if binary else 0o644)
    entries = {name: {"sha256": file_hash(path), "mode": path.stat().st_mode & 0o777}
               for name, path in files(app)}
    write_json(app / "inventory.json", {
        "upstream": REVISION, "lean": (ROOT / "lean-toolchain").read_text().strip(), "files": entries,
    })


def archive(app, target):
    """Build from known files only, independent of temp path, owner, timestamps and filesystem order."""
    with target.open("xb") as stream, gzip.GzipFile(filename="", mode="wb", fileobj=stream,
                                                     mtime=0, compresslevel=6) as zipped:
        with tarfile.open(mode="w|", fileobj=zipped, format=tarfile.PAX_FORMAT) as tar:
            for name, path in files(app):
                info = tarfile.TarInfo("package/" + name)
                info.size = path.stat().st_size
                info.mode = path.stat().st_mode & 0o777
                info.mtime = EPOCH
                with path.open("rb") as payload:
                    tar.addfile(info, payload)
    target.chmod(0o644)
    return file_hash(target)


def verify(app, target):
    entries = dict(files(app))
    with tarfile.open(target, "r:gz") as tar:
        for member in tar:
            name = member.name.removeprefix("package/")
            if (name == member.name or not member.isfile() or member.mtime != EPOCH or
                    member.uid or member.gid or name not in entries):
                raise ValueError(f"unexpected member: {member.name}")
            path = entries.pop(name)
            if path.stat().st_mode & 0o777 != member.mode or path.read_bytes() != tar.extractfile(member).read():
                raise ValueError(f"member differs: {member.name}")
    if entries:
        raise ValueError(f"members missing: {list(entries)}")


def prepare(base):
    require_loopback()
    # Keep build tools and untracked development dependencies outside the distributed closure.
    docs, node, env = full_reference(base)
    build_docs(docs, node, env)
    source = base / "tracked"
    export_reference(source)
    return source, docs


def build(*, with_workspaces=False):
    require_loopback()
    targets = WORKSPACE_NATIVE if with_workspaces else NATIVE
    subprocess.run(["lake", "build", *targets], cwd=ROOT, check=True)
    package = manifest(with_workspaces=with_workspaces)
    suffix = "-workspaces" if with_workspaces else ""
    name = f"vnpm-{package['version']}-linux-{package['cpu'][0]}{suffix}.tgz"
    dest = ROOT / ".lake/dist"
    if dest.resolve() != dest or dest.resolve().is_relative_to(SOURCE):
        raise ValueError(f"invalid output directory: {dest}")
    dest.mkdir(parents=True, exist_ok=True)
    # Only the finished archive needs its temporary link on the output filesystem.
    with (tempfile.TemporaryDirectory(prefix="vnpm-dist-", dir=check_temp_root()) as temp,
          tempfile.TemporaryDirectory(dir=dest) as output_temp):
        base = Path(temp)
        source, docs = prepare(base)
        app = base / "app"
        stage(app, source, docs, package=package, with_workspaces=with_workspaces)
        target = Path(output_temp) / name
        digest = archive(app, target)
        verify(app, target)
        outdir = dest / digest
        if outdir.resolve() != outdir:
            raise ValueError(f"linked destination {outdir}")
        outdir.mkdir(exist_ok=True)
        output = outdir / name
        if output.is_symlink() or (output.exists() and file_hash(output) != digest):
            raise ValueError(f"refusing to replace {output}")
        if not output.exists():
            os.link(target, output)
        print(f"{output} ({output.stat().st_size} bytes, SHA-256 {digest})")
        return output


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--with-workspaces", action="store_true",
                        help="include private Node workspace entry points and the Arborist CLI")
    args = parser.parse_args()
    isolate()
    build(with_workspaces=args.with_workspaces)
