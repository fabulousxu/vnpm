"""Stage pinned runtime dependencies without running npm or package scripts."""

import hashlib
import json
from pathlib import Path
import shutil
import tempfile

from reference import BIN, REVISION, export_reference


EXPECTED = "29df3f33fae94d8c2796533b07792497effb782f90820db5a33f123089660b9b"


def modules(source, package="sigstore", expected="5.0.0"):
    root = source.resolve()/"node_modules"
    todo = [root/package]
    result = {}
    while todo:
        path = todo.pop()
        if path in result:
            continue
        if path.resolve()!=path or not path.is_relative_to(root):
            raise ValueError(f"{package} dependency path escapes installation: {path}")
        manifest = json.loads((path/"package.json").read_text())
        if manifest["name"]=="npm":
            raise ValueError(f"npm cannot be a {package} dependency")
        result[path] = manifest["version"]
        parents = [path/"node_modules",*(p for p in path.parents if p.name=="node_modules" and p.is_relative_to(root))]
        for name in manifest.get("dependencies",{}):
            for parent in parents:
                candidate = parent/name
                if (candidate/"package.json").is_file():
                    todo.append(candidate)
                    break
            else:
                raise FileNotFoundError(name)
    if result[root/package]!=expected:
        raise ValueError(f"unsupported {package} runtime")
    return result


def materialize(source, dest, package="sigstore", expected="5.0.0"):
    source = source.resolve()
    packages = modules(source, package, expected)
    versions = {}
    for path,version in sorted(packages.items()):
        rel = path.relative_to(source)
        versions[rel.as_posix()] = version
        for child in path.rglob("*"):
            if "node_modules" in child.relative_to(path).parts:
                continue
            if child.is_symlink():
                raise ValueError(f"unexpected {package} symlink: {child}")
            if child.is_file():
                target = dest/child.relative_to(source)
                target.parent.mkdir(parents=True,exist_ok=True)
                shutil.copyfile(child,target)
    inventory = json.dumps({"revision":REVISION,"packages":versions},indent=2)+"\n"
    (dest/"inventory.json").write_text(inventory)
    return len(versions)


def digest(root):
    if root.is_symlink() or not root.is_dir():
        raise ValueError("expected a real runtime directory")
    state = hashlib.sha256()
    for path in sorted(root.rglob("*")):
        if path.is_symlink():
            raise ValueError(f"unexpected runtime symlink: {path}")
        if path.is_file():
            state.update(path.relative_to(root).as_posix().encode()+b"\0")
            state.update(hashlib.sha256(path.read_bytes()).digest())
    return state.hexdigest()


def install(source, app):
    lib = app/"lib"
    if lib.is_symlink():
        raise ValueError("refusing a linked application library directory")
    lib.mkdir(exist_ok=True,parents=True)
    target = lib/"vnpm-sigstore"
    with tempfile.TemporaryDirectory(dir=lib) as tmp:
        stage = Path(tmp)/"sigstore"
        count = materialize(source,stage)
        expected = digest(stage)
        if expected!=EXPECTED:
            raise ValueError(f"unexpected provider closure digest {expected}")
        if target.exists() or target.is_symlink():
            if digest(target)!=expected:
                raise ValueError("refusing to replace a different Sigstore installation")
        else:
            stage.rename(target)
    print(f"Sigstore 5.0.0 runtime: {count} dependencies including the provider, sha256={expected}.")
    return target


if __name__=="__main__":
    with tempfile.TemporaryDirectory() as tmp:
        source = Path(tmp)/"npm"
        export_reference(source)
        install(source,BIN.parent)
