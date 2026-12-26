"""libnpmexec/test/index.js and registry lookup, tarball and approval cases.
Only synthetic executables are served. The HTTP suite is fenced to its own port.
"""
from concurrent.futures import ThreadPoolExecutor
import hashlib
from itertools import product
import json

from check_archive import package_bytes
from check_cli import worker_count
from check_exec import xcase, pair, TOOL, META, TRACE, root, p
from check_install_registry import integrity, package, route
from check_patch_cycle import sequence
from check_registry_cli import check_registry_cases, pair as registry_pair
from mock_registry import Reply, compare_results


def tarballs():
    blob = package_bytes(p, extra={"package/x":TOOL})
    for flags,cmd in product([""," --no"," --yes"," --json"," --silent"," --dry-run"," --package-lock-only",
        " --ignore-scripts"," --allow-file=none"," --strict-allow-scripts"," --no-package-lock"," --no-save"],
        ["-- ./p.tgz arg","-- file:./p.tgz --version","--package=./p.tgz -- tool","--package=file:p.tgz -c tool"]):
        yield xcase("exec"+flags+" "+cmd,bins={},data={"project/p.tgz":blob})
    for flags,src in product([""," --json"," --yes"],[None,b"",b"missing",package_bytes(),
            package_bytes({**root,"bin":{"a":"x","b":"y"}})]):
        yield xcase("exec"+flags+" -- ./p.tgz",bins={},data={} if src is None else {"project/p.tgz":src})
    for flags,cmd in product([""," --no"," --yes"," --dry-run"],[
            "--package=./p --package=./q -- tool", "--package=./q --package=./p -- tool",
            "--package=./p --package=./p -c tool", "--package=./q --package=p -c tool"]):
        packages = {"p":p, "q":dict(root,name="q"), "node_modules/p":p}
        yield xcase("exec"+flags+" "+cmd,packages=packages,data={"project/p/x":TOOL})


def reg(cmd, **opts):
    if "bins" not in opts:
        opts["bins"]={}
    return xcase("exec --no-audit "+cmd,**opts)


def tar_response(pkg, script=TOOL):
    blob = package_bytes(pkg,extra={"package/x":script})
    def respond(base,method,path,headers,body):
        if path.endswith(".tgz"):
            return Reply(blob)
        data = {**pkg,"dist":{"tarball":base+"p/-/p.tgz","integrity":integrity(blob)}}
        return Reply({"name":pkg["name"],"dist-tags":{"latest":"1.0.0"},"versions":{"1.0.0":data}})
    return respond


def registry_cases():
    for flags,cmd in product(["","--no","--yes","--json","--silent","--ignore-scripts","--dry-run",
                    "--package-lock-only","--no-package-lock","--no-save","--color=always"],[
            "-- p","-- p@1.0.0 hello","-- p@1 arg","-- p@latest","--package=p -- tool a", "--package=p -c 'echo hi'",
            "-- p@2","-- @s/p@1","-- alias@npm:p@1"]):
        name = "@s/p" if "@s/p" in cmd else "p"
        yield reg(flags+" "+cmd),tar_response({**p,"name":name})
    for flags,kind in product(["","--json","--yes"],["missing","none","two","aliases","named","simple","fail","notar"]):
        child = package(bin={"tool":"bin.js"})
        if kind in ["missing","fail","notar"]:
            reply = route(child,malformed=kind=="missing",status=404 if kind=="notar" else 200,bad=kind=="fail")
        else:
            bins = {"none":None,"two":{"a":"x","b":"q"},"aliases":{"a":"x","p":"x"},
                "named":{"a":"q","p":"x"},"simple":"x"}
            reply = tar_response({**p,"bin":bins[kind]})
        yield reg(flags+" -- p"),reply
    for flags in ["","--no","--yes","--json","--allow-remote=none","--dry-run","--package-lock-only"]:
        yield reg(flags+" -- {URL}p.tgz one"),tar_response(p)
    for flags,policy in product(["","--strict-allow-scripts","--strict-allow-scripts --json","--allow-scripts=p",
                "--dangerously-allow-all-scripts","--dangerously-allow-all-scripts --foreground-scripts",
                "--ignore-scripts","--strict-allow-scripts --ignore-scripts"],
                [None,{"p":True},{"p":False},{"*":True}]):
        yield reg(flags+" -- p",app={**root,"allowScripts":policy}),tar_response(
            {**p,"scripts":{"install":META,"postinstall":TRACE}})
    for flags in ["","--yes","--strict-allow-scripts --allow-scripts=p","--package=p@1","--no"]:
        for installed in ["p","other","deep"]:
            slot = "node_modules/top/node_modules/p" if installed=="deep" else "node_modules/p"
            tree={"prefix/lib/"+slot+"/package.json":json.dumps({**p,"name":installed})}
            if installed=="deep":
                tree["prefix/lib/node_modules/top/package.json"]=json.dumps(root)
            yield reg(flags+" -- "+("tool" if "package=" in flags else "p@1"),
                      data=tree,bins={"prefix/bin/tool":TOOL.replace("cwd:","global:")}),tar_response(p)
    # An exact cache hit must not select a newly advertised executable.
    for flags,bins in product(["","--yes","--no","--json","--silent"],[
            {"cached":"x"},{"a":"y","cached":"x"},{},{"a":"x","cached":"x"}]):
        key = hashlib.sha512(b"p@1.0.0").hexdigest()[:16]
        path = "cache/_npx/"+key+"/"
        data={path+"node_modules/p/package.json":json.dumps({**p,"bin":bins}),path+"package.json":"{}"}
        tools={path+"node_modules/.bin/"+name:TOOL.replace("cwd:",name+":") for name in ["cached","a","tool"]}
        yield reg(flags+" -- p@1.0.0 abc",bins=tools,data=data),tar_response(p)


def check_exec_sources(npm,binary,isolated_env):
    def check(item):
        i,case = item
        a,b = pair(npm,binary,isolated_env,case,"file-"+str(i))
        if a!=b:
            raise AssertionError(("exec archive",i,case,a,b))
    local=list(tarballs())
    with ThreadPoolExecutor(max_workers=worker_count()) as workers:
        list(workers.map(check,enumerate(local)))
    print(f"Exec archives: {len(local)} CLI cases match.")
    from check_reify import pair as install_pair
    local_native=list(local_bindings())
    for i,case in enumerate(local_native):
        a,b=install_pair(npm,binary,isolated_env,case,"bindings-"+str(i))
        if a!=b:
            raise AssertionError(("install bin and binding",i,case,a,b))
    print(f"Executable and binding metadata: {len(local_native)} install cases match.")
    late=[bindcase(flag,kind) for kind in ["native","hidden","reported"]
          for flag in ["--strict-allow-scripts","--strict-allow-scripts --json","--ignore-scripts","--silent",""]]
    check_registry_cases("exec_registry",[*registry_cases(),*lookups(),*late],npm,binary,isolated_env)
    check_exec_workspace(npm, binary, isolated_env)
    from check_exec_git import check_exec_git
    check_exec_git(npm, binary)


def program(name):
    return f"""#!/usr/bin/env node
require('node:fs').writeFileSync('exec-{name}.txt', JSON.stringify([process.argv.length, ...process.argv.slice(2)]))
"""


def check_marker(result, directory, name, args=b"[2]"):
    markers = {k: v for k, v in result[3].items() if "/exec-" in k and k.endswith(".txt")}
    if result[0] or markers != {f"project/{directory}exec-{name}.txt": ("file", 0o644, args)}:
        raise AssertionError(("exec marker", directory, name, result[:3], markers))


def workspace_deps():
    deps = {}
    for version in ["1.0.0", "2.0.0"]:
        dep = {"name": "@npmcli/subdep", "version": version, "bin": {"npx-test": "index.js"}}
        blob = package_bytes(dep, extra={"package/index.js": program("dep-" + version)})
        deps[version] = dep, blob

    def serve(base, method, path, headers, body):
        if path.endswith(".tgz"):
            return Reply(deps[path[1:-4]][1])
        versions = {v: {**pkg, "dist": {"tarball": base + v + ".tgz", "integrity": integrity(blob)}}
                    for v, (pkg, blob) in deps.items()}
        return Reply({"name": "@npmcli/subdep", "dist-tags": {"latest": "2.0.0"}, "versions": versions})
    return serve


def check_exec_workspace(npm, binary, isolated_env):
    """test/lib/commands/exec.js. Check the actual bin, argv and working directory."""
    app = {"name": "@npmcli/npx-package-test", "bin": {"select": "index.js"}}
    for i, (options, args) in enumerate([("", b"[2]"), (" foo 'bar baz'", b'[4,"foo","bar baz"]')]):
        case = xcase("exec -- select" + options, app=app, bins={}, data={"project/index.js": program("select")})
        a, b = pair(npm, binary, isolated_env, case, "select-" + str(i))
        if a != b:
            raise AssertionError(("select", case, a, b))
        check_marker(a, "", "select", args)

    def download(label, case, pkg, marker):
        result = registry_pair("exec_registry", (label, (case, tar_response(pkg, program(marker)))),
                               npm, binary, isolated_env)
        compare_results("exec " + label, *result)
        return result[0]

    app = {"name": "@npmcli/npx-workspace-root-test", "workspaces": ["workspace-a"]}
    member = {"name": "workspace-a"}
    child = {"name": "@npmcli/npx-test", "version": "1.0.0", "bin": {"npx-test": "x"}}
    for i, opt in enumerate(["", "--prefix=.", "--workspace=workspace-a"]):
        case = reg("--yes " + opt + " -- @npmcli/npx-test", app=app, packages={"workspace-a": member})
        result = download("workspace-" + str(i), case, child, "download")
        check_marker(result, "workspace-a/" if opt.startswith("--workspace") else "", "download")
        expected = [("GET", "/@npmcli%2fnpx-test")] * 2 + [("GET", "/p/-/p.tgz")]
        if [(req[0], req[1]) for req in result[4]] != expected:
            raise AssertionError(("exec downloads with no-store", opt, result[4]))

    # Only the rc entry may authorize the install hook. Both bins still run.
    for name in ["canvas", "sharp"]:
        child = {"name": name, "version": "1.0.0", "bin": {name: "x"},
                 "scripts": {"install": "echo installed >> approval"}}
        case = reg("--yes -- " + name, app={**root, "allowScripts": {"sharp": True}},
                   data={"project/.npmrc": "allow-scripts = canvas\n"})
        result = download("policy-" + name, case, child, name)
        check_marker(result, "", name)
        key = hashlib.sha512(name.encode()).hexdigest()[:16]
        entry = f"cache/_npx/{key}/node_modules/{name}/approval"
        approvals = {k: v for k, v in result[3].items() if k.endswith("/approval")}
        expected = {entry: ("file", 0o644, b"installed\n")} if name == "canvas" else {}
        if approvals != expected:
            raise AssertionError(("exec approval", name, approvals))

    for kind in ["local", "deps", "linked"]:
        flags = " --install-strategy=linked" if kind == "linked" else ""
        bins = {"bin": {"npx-test": "index.js"}}
        if kind == "linked":
            initial = {**app, "workspaces": ["workspace-a", "tool"]}
            pkgs = {"workspace-a": {**member, "dependencies": {"tool": "*"}},
                    "tool": {"name": "tool", "version": "1.0.0", **bins}}
            data = {"project/tool/index.js": program("linked")}
        else:
            initial = {**app, **bins}
            pkgs = {"workspace-a": {"name": "@npmcli/npx-workspace-test", **bins}}
            data = {"project/index.js": program("root"), "project/workspace-a/index.js": program("member")}
            if kind == "deps":
                initial["dependencies"] = {"@npmcli/subdep": "1.0.0"}
                pkgs["workspace-a"]["dependencies"] = {"@npmcli/subdep": "2.0.0"}
        case = xcase("", app=initial, packages=pkgs, data=data, bins={}, env={"npm_config_maxsockets": "1"})
        steps = [("install" + flags, None), ("exec -w workspace-a npx-test" + flags, None)]
        installed, executed = sequence(npm, binary, isolated_env, "exec-" + kind, workspace_deps(), case, steps)
        check_marker(executed, "workspace-a/", "linked" if kind == "linked" else "member")
        if executed[4] or (kind != "deps" and installed[4]):
            raise AssertionError(("unexpected registry fallback", kind, installed[4], executed[4]))
        if kind == "deps":
            for prefix, version in [("", "1.0.0"), ("workspace-a/", "2.0.0")]:
                path = f"project/{prefix}node_modules/@npmcli/subdep/package.json"
                if json.loads(installed[3][path][2])["version"] != version:
                    raise AssertionError(("wrong workspace dependency", path, installed[3][path]))
    print("Exec workspace: 13 CLI steps match, including install/exec cycles, argv and authorization.")


def lookups():
    for flags in ["","--yes","--json","--silent","--strict-allow-scripts","--no","--ignore-scripts","--allow-scripts=p"]:
        pkg={**p,"scripts":{"install":"echo installed >> trace"}}
        for control in ["public, max-age=300", "no-cache", "no-store"]:
            yield reg(flags+" -- p"), route(package(bin={"tool":"bin.js"}),doc_cache=control,tar_cache=control)
        for file in ["home/.npmrc","project/.npmrc","prefix/npmrc"]:
            yield reg(flags+" -- p",data={file:"allow-scripts=p\n"}),tar_response(pkg)
        for cached in [None,"{URL}p/-/p.tgz","{URL}old"]:
            local = {**p,**({"resolved":cached} if cached else {})}
            yield reg(flags+" -- p@latest",packages={"node_modules/p":local},bins={"project/node_modules/.bin/tool":TOOL.replace("cwd:","invoked:")}),tar_response(pkg)
    for cmd in ["-- p","-- p@1","-- p@1.0.0","-- p@latest","--package=p -- tool"]:
        for vers in ["0.0.1","2.0.0","1.0.0","1.1.0"]:
            yield reg(cmd,packages={"node_modules/p":{**p,"version":vers}},bins={"project/node_modules/.bin/tool":TOOL.replace("cwd:","found:")}),tar_response(p)

def bindcase(flags,kind):
    # Compare declaration-only, missing and post-extraction discoveries.
    pkg={**p}
    inside={**pkg}
    extra={"package/x":TOOL}
    if kind=="native":
        extra["package/binding.gyp"]="{}"
    if kind=="hidden":
        inside["scripts"]={"install":'echo install >> unexpected'}
    if kind=="reported":
        pkg["hasInstallScript"]=True
        inside["scripts"]={"install":'echo install >> unexpected'}
    blob=package_bytes(inside, extra=extra)
    def resp(base,method,path,headers,body):
        if path.endswith(".tgz"):return Reply(blob)
        return Reply({"name":"p","dist-tags":{"latest":"1.0.0"},"versions":{"1.0.0":{**pkg,"dist":{"tarball":base+"p/-/p-1.0.0.tgz","integrity":integrity(blob)}}}})
    return reg(flags+" -- p"),resp

def local_bindings():
    from check_dependency_scripts import dcase, ALLOW, DENY
    for flags,policy,link in product(["", " --ignore-scripts"," --foreground-scripts"," --strict-allow-scripts"],
                                      [None, ALLOW, DENY],[True,False]):
        base = "" if link else "package/"
        standin = "project/node_modules/.bin/node-gyp"
        yield dcase("i"+flags,policy,link=link,p=p.copy(),scripts={},
                    extra={base+"binding.gyp":"{}",base+"x":TOOL},
                    data={standin:'#!/bin/sh\necho "$1:$npm_lifecycle_event" > calls\n'},executable=(standin,))
