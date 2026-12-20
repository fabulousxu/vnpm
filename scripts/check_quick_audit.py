"""Quick audits on the logical ideal tree and reify summaries."""
from itertools import product
import gzip
import json

from check_audit_cli import advisory, pack, route, workspace, BULK
from check_cli import Case
from check_install_registry import lock, package, route as tar
from check_ls import files
from check_registry_cli import check_registry_cases
from mock_registry import Reply


FLAGS=("", "--json","--color=always","--long","--silent","--json --silent")


def serve(reply, pkg=None):
    registry=tar(pkg)
    def send(url,method,path,headers,data):
        if path==BULK:
            if method!="POST" or headers["content-encoding"]!="gzip" or not json.loads(gzip.decompress(data)):
                raise AssertionError((method,headers,data))
            return reply
        return registry(url,method,path,headers,data)
    return send


def run(cmd,files,reply=Reply(),pkg=None):
    return (Case(cmd+" --ignore-scripts --maxsockets=1",files=files),serve(reply,pkg))


def contexts():
    for flags in FLAGS:
        for data in ({},files({"":{"name":"app","version":"1.0.0"}})):
            for policy in ("","--audit","--no-audit","--location=user","--location=project",
                           "--location=user --audit","--dry-run","--package-lock-only","--offline"):
                yield run("i "+flags+" "+policy,data)
        for policy in ("","--audit","--no-audit","--audit --dry-run","--audit --package-lock-only"):
            yield run("i -g "+policy+" "+flags,files({"":{"name":"app","version":"1.0.0"}}))
        for config in ("audit=true\n","audit=false\n"):
            for option in ("","--audit","--no-audit"):
                yield run("i --package-lock-only "+flags+" "+option,lock()|{"project/.npmrc":config})


def modes():
    for cmd in ["i","ci","prune","dedupe","up","rm p","find-dupes","i --install-strategy=linked"]:
        for mode,flags in product(["","--dry-run","--package-lock-only","--no-audit"],FLAGS):
            yield run(" ".join((cmd,flags,mode)),lock())
    for flags in FLAGS:
        for cmd in ["i","ci","i --no-fund","i --no-save","i --omit=dev","i --omit=optional","i --no-package-lock"]:
            for kind in ("dependencies","devDependencies","optionalDependencies"):
                yield run(cmd+" "+flags,lock(kind=kind))
        for scope in ["","--workspaces=false","-w a","-w @s/b","-w @s/b --include-workspace-root"]:
            yield run("i --package-lock-only "+flags+" "+scope,workspace())


def reports():
    for cmd,flags in product(["i","ci","prune","dedupe","i --install-strategy=linked"],FLAGS):
        for reply in [Reply({"p":[advisory()]}),Reply({"p":[advisory(1,"*","critical")]}),
                      Reply({"p":[advisory(42,"2","low")]}),Reply({"error":"failure"},400),
                      Reply({"error":"disabled"},503),Reply(b"not JSON"),Reply({},headers={"npm-notice":"fixture"})]:
            yield run(cmd+" --package-lock-only --audit-level=low "+flags,lock(),reply)
    for flags in FLAGS:
        pkg=package(scripts={"install":"exit 71"})
        for reply in [Reply(),Reply({"p":[advisory()]})]:
            yield run("i --package-lock-only "+flags,lock(pkg=pkg),reply,pkg)
        for opt in ["--offline","--offline --no-audit","--offline --location=user --audit"]:
            yield run("i --package-lock-only "+flags+" "+opt,lock())
        yield run("i --package-lock-only "+flags,lock(),Reply({"p":[advisory(severity="info")]}))
        for option in ("--omit=dev","--omit=optional"):
            kind="devDependencies" if option=="--omit=dev" else "optionalDependencies"
            yield run(f"i --package-lock-only {flags} {option}",lock(kind=kind))
            yield run(f"i --install-strategy=linked {flags} {option}",lock(kind=kind))


def cases():
    return [*contexts(), *modes(), *reports()]


def check_quick_audit(npm,binary,isolated_env):
    check_registry_cases("quick_audit",cases(),npm,binary,isolated_env)
