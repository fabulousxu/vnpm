"""Arborist reify bundles, including 'rebuild the bundle', 'do not rebuild
the bundle', 'multiple bundles at the same level' and hidden records."""

from concurrent.futures import ThreadPoolExecutor
from io import BytesIO
from itertools import product
import json
import shlex
import tarfile

from check_archive import package_bytes
from check_cli import worker_count
from check_install_global import sample, DOS
from check_install_registry import integrity, package, route
from check_ls import files
from check_patch_cycle import sequence
from check_registry_cli import check_registry_cases, pair as registry_pair
from check_reify import install, pair
from mock_registry import Reply

APP = sample("app")


def bundler(name="p", deps=("b",), **extra):
    return {**sample(name),"dependencies":{key:"*" for key in deps},"bundleDependencies":list(deps),**extra}


def bundle_fixture(children=None,pkg=None,root=None,extra=None):
    pkg = pkg or bundler()
    entries = {**(extra or {})}
    for name,child in (children if children is not None else {"b":sample("b",True)}).items():
        d = "package/node_modules/"+name+"/"
        entries[d+"package.json"] = json.dumps(child) if isinstance(child,dict) else child
        entries[d+"bin.js"] = DOS
    return {**files({"":root or APP}),"project/p.tgz":package_bytes(pkg,extra=entries)}


def cases():
    b = sample("b",True)
    matrix = [
        {"b":b}, {}, {"b":"invalid"}, {"b":{}}, {"b":{"name":"only-name"}},
        {"b":{"version":"1.0.0"}}, {"b":{**b,"name":"@other/p"}},
        {"b":{**b,"_resolved":"not-a-source","_integrity":"not-a-digest","scripts":{"install":"exit 9"}}},
        {"b":package("b",dependencies={"c":"1"}),"c":sample("c",True)},
        {"b":{**b,"dependencies":{"c":"*"}},"b/node_modules/c":sample("c",True)},
        {"b":{**b,"optionalDependencies":{"c":"1"}},"c":sample("c",True)},
        {"b":{**b,"dependencies":{"c":"^9"}},"c":sample("c",True)},
        {"b":{**b,"dependencies":{"missing":"1"}}},
        {"b":{**b,"dependencies":{"c":"*"}},"c":{**sample("c"),"dependencies":{"b":"1"}}},
        {"b":{**b,"bin":"./bin.js"}}, {"b":b,"orphan":sample("orphan",True)},
        {"b":b,"b/node_modules/c":sample("c",True)}, {"b":{**b,"funding":"https://example.invalid"}},
    ]
    for children in matrix:
        data = bundle_fixture(children)
        for flags in [""," -D"," -O"," --no-save"," --no-rebuild-bundle"," --no-bin-links",
                      " --package-lock-only"," --dry-run"," --install-strategy=linked"]:
            yield install("i ./p.tgz"+flags,data)
    for names in [("b",),("@s/b",),("b","@s/b"),("b","c")]:
        children = {k:sample(k,True) for k in names}
        for pkg in [bundler(deps=names),bundler(deps=names,bundleDependencies=True),
                    bundler(deps=names,bundleDependencies=[])]:
            for flags in [""," --install-strategy=nested"," --lockfile-version=2"]:
                yield install("i ./p.tgz"+flags,bundle_fixture(children,pkg))
    for flags in [" --long"," --dry-run"," --lockfile-version=1"," --package-lock-only",
                  " -D --omit=dev"," -O --omit=optional"," --no-package-lock"]:
        yield install("i ./p.tgz"+flags,bundle_fixture(),text=True)
    left = bundle_fixture()
    right = bundle_fixture({"b":sample("b")},bundler("q"))
    for flags in [""," --dry-run"," --no-save"," --package-lock-only"," --no-rebuild-bundle"]:
        yield install("i ./p.tgz ./q.tgz"+flags,{**left,"project/q.tgz":right["project/p.tgz"]})

def registry_bundle(kind="plain"):
    docs = {"p":bundler(),"c":sample("c"),"b":sample("b")}
    children = {"b":sample("b",True)}
    if kind=="transitive":
        children = {"b":package("b",dependencies={"c":"1"}),"c":sample("c",True)}
    elif kind=="shadow":
        docs["p"]["dependencies"]["c"] = "1"
        children = {"b":{**sample("b"),"dependencies":{"c":"1"}},"c":sample("c",True)}
    elif kind=="missing":
        children = {}
    elif kind=="extra":
        children["unused"] = sample("unused")
    elif kind=="bin":
        docs["p"]["bin"] = {"parent":"bin.js"}
    elif kind=="scripts":
        children["b"]["scripts"] = {"install":"exit 3"}
    blobs = {key:package_bytes(pkg) for key,pkg in docs.items()}
    blobs["p"] = bundle_fixture(children,docs["p"],extra={"package/bin.js":DOS})["project/p.tgz"]

    def serve(base,method,path,headers,body):
        key = path.split("/")[1]
        if key not in docs:
            return Reply({"error":"unknown package"},404)
        if path.endswith(".tgz"):
            return Reply(blobs[key])
        dist = {"tarball":base+key+"/-/pkg.tgz","integrity":integrity(blobs[key])}
        pkg = {**docs[key],"dist":dist}
        return Reply({"name":key,"dist-tags":{"latest":"1.0.0"},"versions":{"1.0.0":pkg}})
    serve.kind = kind
    return serve


def registries():
    for kind,flags in product(["plain","transitive","shadow","missing","extra","bin","scripts"],
                              [""," -D"," --no-rebuild-bundle"," --no-save"," --package-lock-only",
                               " --dry-run"," --install-strategy=linked"]):
        yield install("i p --maxsockets=1"+flags,files({"":APP})),registry_bundle(kind)
    for flags in [""," --no-save"," --no-bin-links"," --package-lock-only"," --dry-run"]:
        yield install("i p c --maxsockets=1"+flags,files({"":APP})),registry_bundle("shadow")


def sequences():
    # During global replacement Arborist moves aside the old archive
    # before checking the new bundle's bin paths (reify.js, diff.js).
    leaf = sample("b", True)
    nested = {"b": {**sample("b"), "dependencies": {"q": "*"}}, "b/node_modules/q": sample("q", True)}
    for children, extra in [({"b": leaf}, {}), (nested, {}),
                            ({"b": leaf}, {"package/node_modules/.bin/run": "echo bundled\n"})]:
        for scope, option in product(["", " -g"], ["", " --no-bin-links", " --no-rebuild-bundle"]):
            data = bundle_fixture(children, extra=extra)
            cmd = "i ./p.tgz" + scope + option
            yield route(), install("i", data), [(cmd, None), (cmd, None), ("rm p" + scope + option, None)]
    for kind in ["plain","transitive","bin","scripts","missing"]:
        cmds = ["i p","i","ci","i --dry-run","i --package-lock-only","prune","rm p"]
        yield registry_bundle(kind),install("i",files({"":APP})),[(cmd+" --maxsockets=1",None) for cmd in cmds]
    for children in [{"b":sample("b",True)}, {"b":package("b",dependencies={"c":"1"}),"c":sample("c",True)}, {}]:
        data = bundle_fixture(children)
        cmds = ["i ./p.tgz","i","ci","i --dry-run","i --package-lock-only","prune","rm p"]
        yield route(),install("i",data),[(cmd,None) for cmd in cmds]

def more_local():
    for flags in [""," --no-rebuild-bundle"," --dry-run"," --package-lock-only"," --no-save",
                  " --no-bin-links"," --install-strategy=nested"]:
        data = {**files({"":APP,"p":bundler(),"p/node_modules/b":sample("b",True)}),
                "project/p/node_modules/b/bin.js":DOS}
        yield install("i ./p --install-links"+flags,data)
        yield install("i ./p"+flags,data)
        for kind in ["dependencies","devDependencies","optionalDependencies"]:
            root = {**APP,kind:{"p":"file:p.tgz"}}
            yield install("i"+flags,bundle_fixture(root=root))
        data = bundle_fixture({"b":{**sample("b"),"dependencies":{"c":"*"}},"c":sample("c",True)})
        yield install("i alias@file:p.tgz"+flags,data)
        yield install("i ./p.tgz -g"+flags,data)
        yield install("i ./p.tgz -w w"+flags,{**bundle_fixture(),**files({"":{**APP,"workspaces":["w"]},"w":sample("w")})})

def replacements():
    for prev,version in product([True,False],["1.0.0","0.1.0"]):
        old = {**bundler(),"version":"0.2.0"}
        if not prev:
            old.pop("bundleDependencies")
        b = {**sample("b",True),"version":version}
        names = {"node_modules/p":old,"node_modules/p/node_modules/b":b}
        for child in [sample("b",True),sample("b"),{**sample("b"),"version":"2.2.2"}]:
            data = {**bundle_fixture({"b":child}),**files(names),
                    "project/node_modules/p/node_modules/b/old":"do not retain",
                    "project/node_modules/p/node_modules/b/bin.js":"previous"}
            for cmd in ["i ./p.tgz","i ./p.tgz --dry-run","i ./p.tgz --no-save"]:
                yield install(cmd,data)


def different_directory(npm,binary,isolated_env):
    for flags in ["--dry-run","--package-lock-only"]:
        data = {**files({"":APP,"p":bundler(),"p/node_modules/b":sample("b")}),
                "p/package.json":json.dumps(sample("unrelated")),"p/note":"do not copy"}
        a,b = pair(npm,binary,isolated_env,install("i ./p "+flags,data),"bundle-dir-"+flags)
        copied = [entry[2] for k,entry in a[3].items() if "/content-v2/" in k and entry[0]=="file"]
        if (a[0]!=0 or b[0]!=1 or b"EINSTALL" not in b[2] or len(copied)!=1 or
                any("/content-v2/" in k or "/index-v5/" in k for k in b[3]) or
                any(b[3][k][2]!=v.encode() for k,v in data.items()) or
                "project/package-lock.json" in b[3]):
            raise AssertionError(("sibling directory must stay uncached",a,b))
        with tarfile.open(fileobj=BytesIO(copied[0]),mode="r:gz") as tgz:
            if (json.load(tgz.extractfile("package/package.json"))!=sample("unrelated") or
                    tgz.extractfile("package/note").read()!=b"do not copy"):
                raise AssertionError("unexpected sibling archive")
    print("Bundle directory: two unrelated sibling archives rejected instead of cached.")


def check_extra(npm,binary,isolated_env,group):
    # The extra package reports two 404s upstream. Compare both requests
    # exactly and require that every other observation agrees.
    if len(group)!=4:
        raise AssertionError("missing extra payload examples")
    for i,item in enumerate(group):
        a,b = registry_pair("install_bundles",("extra-"+str(i),item),npm,binary,isolated_env)
        if (a[0]!=0 or a[:4]!=b[:4] or a[4][:2]!=b[4] or [r[1] for r in b[4]]!=["/p","/p/-/pkg.tgz"] or
                any("/node_modules/unused" in k for k in b[3])):
            raise AssertionError(("extra payload",i,a,b))
        headers = {**a[4][0][2],"pacote-pkg-id":"registry:unused"}
        accept = "application/vnd.npm.install-v1+json; q=1.0, application/json; q=0.8, */*"
        wanted = [("GET","/unused",{**headers,"accept":accept},b""),("GET","/unused",headers,b"")]
        if a[4][2:]!=wanted:
            raise AssertionError(("unexpected upstream lookup",a[4]))
    print(f"Extra bundle entries: {len(group)} cases with no vnpm registry lookups for undeclared packages.")


def check_install_bundles(npm,binary,isolated_env):
    local = [*cases(),*more_local(),*replacements()]
    repeated = list(sequences())

    def compare(item):
        i,c = item
        a,b = pair(npm,binary,isolated_env,c,"bundle-"+str(i))
        if a!=b:
            raise AssertionError((i,c,a,b))

    def repeat(item):
        i,(serve,initial,steps) = item
        sequence(npm,binary,isolated_env,"bundle-"+str(i),serve,initial,steps)

    regular,extra = [],[]
    for case,serve in registries():
        flags = set(shlex.split(case.args))
        preview = {"--dry-run","--package-lock-only","--install-strategy=linked"}
        group = extra if serve.kind=="extra" and not flags & preview else regular
        group.append((case,serve))
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare,enumerate(local)))
        list(pool.map(repeat,enumerate(repeated)))
    print(f"Install bundles: {len(local)} local cases and {sum(len(x[2]) for x in repeated)} repeat steps match.")
    check_registry_cases("install_bundles",regular,npm,binary,isolated_env)
    check_extra(npm,binary,isolated_env,extra)
    different_directory(npm,binary,isolated_env)
