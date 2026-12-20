"""test/lib/commands/patch.js, add and the bare-name shortcut."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import re

from check_cli import Case, worker_count
from check_install_cli import sample
from check_install_registry import package, route
from check_ls import files
from check_reify import install
from check_registry_cli import check_registry_cases, pair
from mock_registry import compare_results
from offline_pair import pair as offline_pair
from reference import BIN


def installed(name="p",versions=("1.0.0",),source="*"):
    app,*_ = sample()
    data = {"":{**app,"dependencies":{name:source}}}
    for i,version in enumerate(versions):
        base = ""
        if i:
            base = f"node_modules/q{i}/"
            data[base[:-1]] = package(f"q{i}",dependencies={name:"*"})
        data[base+"node_modules/"+name] = package(name,version)
    return files(data)


def offline_cases():
    for args in ["add", "add a b", "p q", "add ./q", "foo@file:q", "foo@https://invalid.example/foo.tgz",
                 "file:dir", "@", "@scope", "add p", "p@latest", "p@*", "add @x/p", "add p@^3", "add p@3.1.0",
                 "p@2", "p@^1", "p@2.1.0"]:
        for data in [{}, installed(versions=["1.0.0","2.0.0","2.1.0"]), installed(source="file:p")]:
            yield install("patch "+args+" --edit-dir=work/p",data)
    for name in ["p","@x/p"]:
        for source in ["./p","file:p.tgz","https://example.invalid/x.tgz","git+https://invalid.example/p.git","npm:q@*"]:
            yield install("patch "+name+" --edit-dir=work/p",installed(name,source=source))
        data = installed(name,versions=["1.0.0","1.0.0"])
        data.update(files({"node_modules/q1":package("q1",dependencies={name:"file:p"})}))
        yield install("patch "+name+" --edit-dir=work/p",data)


def cases():
    for name in ["p","@x/p"]:
        pkg = package(name,bin={"run":"bin.js"})
        for command,data in product(["add "+name,name,name+"@1.0.0","add "+name+"@^1",name+"@1",
                                     name+"@latest",name+"@2.0.0",name+"@2",name+"@next"],
                                    [{},installed(name),installed(name,["1.0.0","2.0.0"])]):
            yield install("patch "+command+" --edit-dir=edit",data),route(pkg)
        for flags in ["--silent","--json","--umask=077","--dry-run","--package-lock-only","--no-bin-links",
                      "--no-save","--color=always"]:
            yield Case("patch add "+name+"@1.0.0 --edit-dir='work/with spaces' "+flags),route(pkg)
        data = {"project/edit/file":"old","project/edit/sub/item":"old"}
        yield install("patch "+name+"@1.0.0 --edit-dir=edit --ignore-existing",data),route(pkg)
        for options in [dict(status=403),dict(malformed=True),dict(status=404),dict(alg=None),
                        dict(alg="sha1"),dict(bad=True),dict(doc_cache="max-age=3600"),dict(tar_cache="max-age=3600")]:
            yield install("patch add "+name+"@1.0.0 --edit-dir=edit"),route(pkg,**options)


def canonical(label,expected,r):
    status,stdout,stderr,tree,requests = r
    match = re.fullmatch(rb"You can now edit the following directory: (.+/tmp/npm-patch/([^/\n]+))\n"
                         rb"When done, run: npm patch commit \1\n",stdout)
    if status or not match or not re.fullmatch(re.escape(expected.encode())+rb"-[A-Za-z0-9]{6}",match[2]):
        raise AssertionError((label,"edit directory",status,stdout,stderr))
    raw = BIN.parent/"patch_add-raw"/(label+".txt")
    raw.parent.mkdir(exist_ok=True,parents=True)
    raw.write_bytes(stdout)
    name = match[2].decode()
    path = "tmp/npm-patch/"+name
    if tree.get(path)!=("dir",) or path+"/package.json" not in tree:
        raise AssertionError((label,"package not extracted into advertised path",tree))
    keys = {("tmp/npm-patch/<edit>"+k[len(path):] if k==path or k.startswith(path+"/") else k):v
            for k,v in tree.items()}
    if len(keys)!=len(tree):
        raise AssertionError(("duplicate key",keys))
    return status,stdout.replace(match[2],b"<edit>"),stderr,keys,requests


def generated(npm,binary,isolated_env):
    for i,name in enumerate(["p","@x/p"]):
        pkg = package(name)
        item = (1000+i,(install("patch "+name+"@1.0.0"),route(pkg)))
        a,b = pair("patch_add",item,npm,binary,isolated_env)
        expected = name.replace("/","+")+"@1.0.0"
        compare_results(name,canonical(f"{i}-npm",expected,a),canonical(f"{i}-vnpm",expected,b))
    print("Patch temporary directories: 2 normalized paths and full contents match.")


def safety(npm,binary,isolated_env):
    for i,options in enumerate(["","ignore-existing=true\n"]):
        data = {"project/edit/previous":"keep","project/.npmrc":options}
        item = (2000+i,(install("patch p@1.0.0 --edit-dir=edit",data),route()))
        a,b = pair("patch_add",item,npm,binary,isolated_env)
        if (a[0] or a[2] or "project/edit/previous" in a[3] or "project/edit/test" not in a[3]
                or b[0]!=1 or b"EPATCHUNSAFE" not in b[1] or b"EPATCHUNSAFE" not in b[2]
                or b[3].get("project/edit/previous")!=("file",0o644,b"keep")
                or any(k.startswith("project/edit/") and k!="project/edit/previous" for k in b[3])):
            raise AssertionError((i,"existing directory",a,b))
        rest = lambda tree: {k:v for k,v in tree.items() if not k.startswith("project/edit/")}
        if rest(a[3])!=rest(b[3]) or a[4]!=b[4]:
            raise AssertionError((i,"requests or files outside edit directory",a,b))
    print("Patch edit safety: 2 directory retention differences verified independently.")


def check_patch_add(npm,binary,isolated_env):
    items = list(offline_cases())

    def compare(item):
        i,case = item
        a,b = offline_pair(npm,binary,isolated_env,case,i)
        if a!=b:
            raise AssertionError((i,case,a,b))
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare,enumerate(items)))
    print(f"Patch add offline: {len(items)} CLI cases match.")
    check_registry_cases("patch_add",list(cases()),npm,binary,isolated_env)
    generated(npm,binary,isolated_env)
    safety(npm,binary,isolated_env)
