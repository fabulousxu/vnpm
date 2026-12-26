"""Dispatch and argument evidence against the fixed npm export.

The smoke scenarios are representative entry points. They are not a claim
that all combinations of the help flags work. The linked command suites
remain mandatory and run separately.
"""
import argparse
import ast
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, replace
import json
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import time

from check_cli import fixture, snapshot, worker_count
from check_command_coverage import check_workspace_dispatch, render_workspace_dispatch
from check_fetch import normalize_cache
from check_fund import viewer_case
from check_registry_cli import pair
from mock_registry import Registry, Reply, compare_results
from test_ports import guard
from help_data import metadata
from reference import BIN, REVISION, ROOT, SOURCE, export_reference, isolated_env
import check_access
import check_deprecate
import check_dist_tag
import check_login
import check_membership
import check_owner
import check_package_url
import check_profile
import check_search
import check_stage
import check_stage_download
import check_token
import check_trust
import check_unpublish


@dataclass(frozen=True)
class Scenario:
    handler: str|None
    suite: str
    args: str=""
    exit_code: int=0


def registry(path):
    if path=="login":
        return check_login.web()
    if path.startswith("stage ") and path!="stage publish":
        return Reply(check_stage_download.DATA) if path=="stage download" else check_stage.route()
    if path.startswith("trust "):
        return check_trust.echo
    return {
        "profile":check_profile.route(), "token":check_token.route(),
        "org":check_membership.groups, "team":check_membership.groups, "access":check_access.roles,
        "owner":check_owner.registry(), "deprecate":check_deprecate.replies(),
        "undeprecate":check_deprecate.replies(), "dist-tag":check_dist_tag.route(),
        "unpublish":check_unpublish.route(), "view":check_package_url.route(),
        "whoami":Reply({"username":"test-user"}), "logout":Reply({}),
        "ping":Reply({"error":"fixture status"},401), "doctor":Reply({"ok":True}),
        "search":Reply({"objects":[],"total":0}),
    }.get(path,Reply({"error":"unexpected request"},500))


INSTALL="--no-audit --no-fund --ignore-scripts --json"
UID=check_stage.ID
SCENARIOS={
    "access":Scenario("access","access","list packages user --json"),
    "approve-scripts":Scenario("installScripts","script_commands","fixture@1 --json"),
    "audit":Scenario("audit","audit_cli","--json"),
    "bugs":Scenario("bugs","package_url","--no-browser"),
    "cache":Scenario("cache","cache_cli","ls"),
    "ci":Scenario("install","ci",INSTALL),
    "completion":Scenario("completion","completion"),
    "config":Scenario("config","config","get tag"),
    "dedupe":Scenario("install","reify",INSTALL),
    "deny-scripts":Scenario("installScripts","script_commands","fixture@1 --json"),
    "deprecate":Scenario("deprecate","deprecate","p@1 message --dry-run"),
    "diff":Scenario("diff","diff_cli","--diff=. --diff=./other --diff-name-only --ignore-scripts"),
    "dist-tag":Scenario("distTag","dist_tag","list p"),
    "docs":Scenario("docs","package_url","--no-browser"),
    "doctor":Scenario("doctor","doctor","ping"),
    "edit":Scenario("edit","browse","not-installed",254),
    "exec":Scenario("exec","exec","--call='echo via-exec'"),
    "explain":Scenario("explain","explain","not-installed --json",1),
    "explore":Scenario("explore","browse","not-installed",254),
    "find-dupes":Scenario("install","reify",INSTALL),
    "fund":Scenario("fund","fund","--json"),
    "get":Scenario("config","config","tag"),
    "help":Scenario("help","help"),
    "help-search":Scenario("helpSearch","help","missing-marker"),
    "init":Scenario("init","init","--yes --ignore-scripts --no-workspaces-update"),
    "install":Scenario("install","install_cli",INSTALL),
    "install-ci-test":Scenario("installTest","root_lifecycle",INSTALL),
    "install-scripts":Scenario("installScripts","script_commands","ls --json"),
    "install-test":Scenario("installTest","root_lifecycle",INSTALL),
    "link":Scenario("link","link",INSTALL),
    "ll":Scenario("listing","ls","--json"),
    "login":Scenario("login","login","--no-browser"),
    "logout":Scenario("logout","logout"),
    "ls":Scenario("listing","ls","--all --json"),
    "org":Scenario("membership","membership","ls @s --json"),
    "outdated":Scenario("outdated","outdated","--json"),
    "owner":Scenario("owner","owner","ls pkg"),
    "pack":Scenario("pack","pack","--dry-run --ignore-scripts --json"),
    "patch":Scenario("patch","patch_catalog","ls --json"),
    "ping":Scenario("ping","ping","--json",1),
    "pkg":Scenario("pkg","pkg","get name version"),
    "prefix":Scenario("prefixPath","cli"),
    "profile":Scenario("profile","profile","get --json"),
    "prune":Scenario("install","reify",INSTALL),
    "publish":Scenario("publish","publish_cli","--dry-run --json --ignore-scripts"),
    "query":Scenario("query","query_cli",":root"),
    "rebuild":Scenario("rebuild","rebuild","--ignore-scripts"),
    "repo":Scenario("repo","package_url","--no-browser"),
    "restart":Scenario("script","run"),
    "root":Scenario("root","cli"),
    "run":Scenario("script","run","demo -- one two"),
    "sbom":Scenario("sbom","sbom","--sbom-format=cyclonedx"),
    "search":Scenario("searchRegistry","search","fixture --json"),
    "set":Scenario("config","config","tag=local"),
    "stage":Scenario(None,"stage","missing",1),
    "stage publish":Scenario("publish","publish_cli","--dry-run --json --ignore-scripts"),
    "stage list":Scenario("stage","stage","--json"),
    "stage view":Scenario("stage","stage",UID+" --json"),
    "stage approve":Scenario("stage","stage",UID+" --json"),
    "stage reject":Scenario("stage","stage",UID+" --json"),
    "stage download":Scenario("stage","stage_download",UID+" --json"),
    "start":Scenario("script","run"),
    "stop":Scenario("script","run"),
    "team":Scenario("membership","membership","ls s:team --json"),
    "test":Scenario("script","run"),
    "token":Scenario("token","token","list --json"),
    "trust":Scenario(None,"trust","missing",1),
    "trust github":Scenario("trust","trust",check_trust.G.split(" ",1)[1]+" --dry-run"),
    "trust gitlab":Scenario("trust","trust",check_trust.L.split(" ",1)[1]+" --dry-run"),
    "trust circleci":Scenario("trust","trust",check_trust.C.split(" ",1)[1]+" --dry-run"),
    "trust list":Scenario("trust","trust","pkg --json"),
    "trust revoke":Scenario("trust","trust","pkg --id="+check_trust.U+" --dry-run"),
    "undeprecate":Scenario("deprecate","deprecate","p@1 --dry-run"),
    "uninstall":Scenario("install","reify","fixture "+INSTALL),
    "unpublish":Scenario("unpublish","unpublish","p@1.2.3 --dry-run --json"),
    "update":Scenario("install","reify",INSTALL),
    "version":Scenario("version","version","--json"),
    "view":Scenario("view","view","p@1.0.0 name version --json"),
    "whoami":Scenario("whoami","whoami","--json"),
}


def example(path,spelling):
    sample=SCENARIOS[path]
    pkg={"name":"sample","version":"1.2.3","description":"example","license":"MIT",
         "repository":"github:sample/demo","funding":"https://example.invalid/help",
         "scripts":{cmd:"echo via-"+cmd for cmd in ("test","start","stop","restart","demo")}}
    lock={"name":pkg["name"],"version":pkg["version"],"lockfileVersion":3,"requires":True,
          "packages":{"":{"name":pkg["name"],"version":pkg["version"],"license":pkg["license"]}}}
    files={"project/package.json":json.dumps(pkg),"project/package-lock.json":json.dumps(lock),
           "project/other/package.json":'{"name":"other","version":"1.0.0"}'}
    if path.split()[0] in {"whoami","logout","access","org","team","token","profile","trust","stage",
                           "publish","unpublish","deprecate","undeprecate"}:
        files["home/.npmrc"]="{AUTH_SCOPE}:_authToken=fixture-matrix\n"
    if path in {"approve-scripts","deny-scripts","install-scripts"}:
        pkg["dependencies"]={"fixture":"1"}
        child={"name":"fixture","version":"1.0.0","scripts":{"install":"echo forbidden > forbidden"}}
        files["project/node_modules/fixture/package.json"]=json.dumps(child)
        files["project/package.json"]=json.dumps(pkg)
        lock["packages"][""]["dependencies"]=pkg["dependencies"]
        lock["packages"]["node_modules/fixture"]={"name":"fixture","version":"1.0.0",
            "resolved":"https://registry.invalid/fixture/-/fixture-1.0.0.tgz","hasInstallScript":True}
        files["project/package-lock.json"]=json.dumps(lock)
    args=[*spelling.split(),*shlex.split(sample.args)]
    return viewer_case(args,files,env={"UV_THREADPOOL_SIZE":"1"}),registry(path)


def scenarios(aliases):
    return [(p,p) for p in SCENARIOS]+[(target,alias) for alias,target in aliases.items()]


# One independent invocation per actual option reference. The separate
# check_options suite covers word-level spelling and invalid typed values.
# Keep all command effects local to example(), including any child shell.
EXAMPLES = {
    "access": "public", "allow-directory": "root", "allow-file": "none", "allow-git": "none",
    "allow-remote": "none", "allow-scripts": "fixture", "audit": "false", "audit-level": "moderate",
    "auth-type": "web", "before": "2024-02-29T12:34:56Z", "browser": "false", "cache": "./cmd-cache",
    "call": "echo option-example", "cidr": "192.0.2.0/24", "color": "always", "commit-hooks": "false",
    "context-id": check_trust.V, "cpu": "x64", "dangerously-allow-all-scripts": "false", "depth": "1",
    "diff": ".", "diff-dst-prefix": "b/", "diff-src-prefix": "a/", "diff-unified": "5",
    "edit-dir": "./edits", "editor": "custom", "environment": "demo", "expect-result-count": "1",
    "expires": "30", "file": "ci.yml", "git-tag-version": "false", "id": check_trust.U,
    "include": "dev", "init-author-name": "Example", "init-author-url": "https://example.test/",
    "init-license": "MIT", "init-module": "./missing-init.cjs", "init-type": "module", "init-version": "2.1.0",
    "install-strategy": "nested", "libc": "glibc", "location": "project", "min-release-age": "1",
    "min-release-age-exclude": "fixture", "name": "local fixture", "omit": "optional",
    "org-id": check_trust.U, "orgs": "sample", "orgs-permission": "read-only", "os": "linux",
    "otp": "123456", "pack-destination": ".", "package": "./other", "packages": "sample",
    "packages-and-scopes-permission": "read-only", "password": "test-only", "patches-dir": "patches",
    "pipeline-definition-id": check_trust.V, "preid": "rc", "project": "org/sub/r",
    "project-id": check_trust.V, "provenance": "false", "provenance-file": "missing.json",
    "registry": "{URL}", "repository": "org/repo", "sbom-format": "spdx", "sbom-type": "application",
    "scope": "@s", "scopes": "@s", "script-shell": "/bin/sh", "searchexclude": "skip-me",
    "searchlimit": "3", "searchopts": "size=2", "shell": "/bin/sh", "sign-git-tag": "false",
    "tag": "next", "to": "demo", "token-description": "fixture", "vcs-origin": "github.com/org/repo",
    "viewer": "custom", "which": "1", "workspace": "missing",
}


def option_examples(raw):
    flags = {row[0]: row for row in raw["flags"]}
    for parent, name, _, _, refs, *_ in raw["docs"]:
        path = (parent + " " + name).strip()
        for ref in refs or []:
            _, key, _, _, _, aliases, _, _, boolean = flags[ref]
            value = EXAMPLES.get(key, "true" if boolean else None)
            if value is None:
                raise AssertionError(("missing matrix value", path, ref))
            case, route = example(path, path)
            words = list(case.args)
            # Replace an existing value in this extra invocation only.
            # Leave diff's second input in place and never touch script args.
            end = words.index("--") if "--" in words else len(words)
            spellings = ["--" + spelling for spelling in (key, *aliases)]
            target = "--" + key + "=" + value
            for i, word in enumerate(words[:end]):
                if word.split("=", 1)[0] in spellings or word == "--no-" + key:
                    count = 2 if not boolean and "=" not in word else 1
                    words[i:i + count] = [target]
                    break
            else:
                words.insert(end, target)
            if (path in ("publish", "stage publish", "unpublish", "deprecate", "undeprecate")
                    and not {"--dry-run", "--dry-run=true"}.intersection(words)):
                raise AssertionError(("missing dry run", path, ref))
            yield path, ref, replace(case, args=words), route


WORKSPACE_FLAGS = {"workspace", "workspaces", "include-workspace-root"}


def workspace_examples(raw):
    # Unlike the missing-workspace checks, start with two discoverable,
    # locally linked children. Keep both the lock and installed graph.
    for path, ref, case, reply in option_examples(raw):
        if ref not in WORKSPACE_FLAGS:
            continue
        files = dict(case.files)
        package = json.loads(files["project/package.json"])
        package["workspaces"] = ["packages/*"]
        files["project/package.json"] = json.dumps(package)
        lock = json.loads(files["project/package-lock.json"])
        lock["packages"][""]["workspaces"] = package["workspaces"]
        links = dict(case.links)
        for key in ("a", "b"):
            name = "fixture-" + key
            folder = "packages/" + key
            dependency = {"name": name, "version": "1.0.0", "license": "MIT"}
            child = {**dependency, "scripts": {"demo": "echo via-" + name, "test": "echo test-" + name},
                     "repository": "github:sample/" + name, "funding": "https://example.test/" + name,
                     "description": "workspace " + key}
            files[f"project/{folder}/package.json"] = json.dumps(child)
            links[f"project/node_modules/{name}"] = "../" + folder
            lock["packages"][folder] = dependency
            lock["packages"]["node_modules/" + name] = {"resolved": folder, "link": True}
        files["project/package-lock.json"] = json.dumps(lock)
        args = ["--workspace=fixture-a" if word == "--workspace=missing" else word for word in case.args]
        if ref == "include-workspace-root":
            args.insert(args.index("--include-workspace-root=true"), "--workspaces=true")
        yield path, ref, replace(case, files=files, links=links, args=args), reply


def workspace_targets(raw):
    for path, ref, case, reply in workspace_examples(raw):
        if path == "diff":
            files = dict(case.files)
            for key in ("a", "b"):
                files[f"project/packages/{key}/other/package.json"] = files["project/other/package.json"]
            yield path, ref, replace(case, files=files), reply
        elif path == "explain":
            args = ["fixture-a" if word == "not-installed" else word for word in case.args]
            yield path, ref, replace(case, args=args), reply


def option_targets(raw):
    for path, ref, case, reply in option_examples(raw):
        files, args, dirs = dict(case.files), list(case.args), case.dirs
        if ref == "allow-scripts-pending":
            args.remove("fixture@1")
        elif (path, ref) == ("install-scripts", "all"):
            args[args.index("ls")] = "approve"
        elif ref == "allow-scripts" and path != "exec":
            args.append("--global")
            if "--ignore-scripts" not in args:
                args.append("--ignore-scripts")
            dirs += ("prefix/lib/node_modules",)
            if path in {"install", "install-test"}:
                args.append("./other")
        elif (path, ref) == ("link", "global"):
            args[args.index("--global=true")] = "--global=false"
        elif (path, ref) == ("link", "dry-run") or (ref == "global" and path in
                                                     {"diff", "ll", "ls", "outdated", "query", "rebuild"}):
            dirs += ("prefix/lib/node_modules",)
            files["prefix/lib/package.json"] = files["project/package.json"]
            files["prefix/lib/other/package.json"] = files["project/other/package.json"]
        elif (path, ref) in {("edit", "editor"), ("explore", "shell"), ("explain", "json")}:
            args[args.index("not-installed")] = "other"
            files["project/node_modules/other/package.json"] = files["project/other/package.json"]
            if path == "explore":
                args += ["--", "echo", "in-other"]
        elif (path, ref) == ("ping", "registry"):
            reply = Reply({"ok": True})
        elif (path, ref) == ("search", "offline"):
            args[args.index("--offline=true")] = "--offline=false"
        else:
            continue
        yield path, ref, replace(case, args=args, files=files, dirs=dirs), reply


def check_cached_search(npm, binary):
    # Exercise --offline=true across both cache writers and readers.
    programs = [["node", "--no-global-search-paths", npm / "bin/npm-cli.js"], [binary]]
    for i, control in enumerate(("max-age=600", "max-age=0")):
        reply = check_search.response(headers={"cache-control": control})
        with Registry(lambda *_: reply) as server, tempfile.TemporaryDirectory(dir=npm.parent) as td:
            root = Path(td) / "fixture"
            expected = []
            for mode in range(4):
                root.mkdir()
                case, _ = example("search", "search")
                cwd, env = fixture(case, root, isolated_env)
                env.update(server.env())
                known = set()
                for step in range(2):
                    server.requests.clear()
                    args = [*case.args, "--offline=true" if step else "--offline=false"]
                    cmd = programs[mode if mode < 2 else (mode + step) % 2]
                    start = time.time_ns() // 1_000_000
                    proc = subprocess.run([*guard([server.server.server_port], cmd), *args],
                                          cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                                          capture_output=True, timeout=40)
                    end = time.time_ns() // 1_000_000
                    raw = BIN.parent / "matrix-option-raw" / f"search-{i}-{mode}-{step}"
                    files = normalize_cache(snapshot(root), raw, start, end, known)
                    got = proc.returncode, proc.stdout, proc.stderr, files, list(server.requests)
                    if proc.returncode or len(server.requests) != 1 - step or not json.loads(proc.stdout):
                        raise AssertionError((i, mode, step, proc, server.requests))
                    if mode == 0:
                        expected.append(got)
                    else:
                        compare_results(f"cached search {i} {mode} {step}", expected[step], got)
                    if step and got[1:4] != expected[0][1:4]:
                        raise AssertionError(("offline search changed result or files", i, mode))
                shutil.rmtree(root)
    print("Cached search: 16 CLI invocations with fresh and expired entries.")


MATRIX = ROOT / "docs/COMMANDS.md"


def test_file(path):
    # stage/index.js exercises stage publish. trust has no parent test file.
    if path == "trust":
        return None
    if path in ("stage", "stage publish"):
        return "stage/index.js"
    return path.replace(" ", "/") + ".js"


def check_sources():
    files = subprocess.check_output([
        "git", "--no-optional-locks", "-C", SOURCE, "ls-tree", "-r", "--name-only",
        REVISION, "test/lib/commands"], text=True).splitlines()
    expected = {"test/lib/commands/" + name for p in SCENARIOS if (name := test_file(p))}
    if set(files) != expected:
        raise AssertionError(f"unmapped upstream command files: {set(files) ^ expected}")
    check_connected({sample.suite for sample in SCENARIOS.values()})
    return len(files)


def check_connected(suites):
    runner = ast.parse((ROOT / "scripts/differential.py").read_text())
    imports = {n.module: {a.asname or a.name for a in n.names}
               for n in runner.body if isinstance(n, ast.ImportFrom)}
    main = next(n for n in runner.body if isinstance(n, ast.FunctionDef) and n.name == "main")
    used = {n.id for n in ast.walk(main) if isinstance(n, ast.Name) and isinstance(n.ctx, ast.Load)}
    for suite in suites:
        module = "check_" + suite
        if not (ROOT / f"scripts/{module}.py").is_file() or not (imports.get(module, set()) & used):
            raise AssertionError(f"{module} is missing or disconnected from the default differential suite")


def check_load_all_commands(catalog, raw):
    # test/lib/load-all-commands.js checks that each of the four counts
    # is positive. Compare group membership as well where it is observable.
    for key in ("completion", "ignoreImplicitWorkspace", "workspaces", "noParams"):
        expected, observed = raw["groups"][key], catalog["groups"][key]
        if not expected or not observed:
            raise AssertionError(("empty command group", key, expected, observed))
        if key == "completion":
            # An async JS provider may legitimately return no words for
            # this cursor. Every nonempty Lean response must have a provider.
            if not set(observed).issubset(expected):
                raise AssertionError(("completion without a provider", observed, expected))
        elif observed != expected:
            raise AssertionError(("command group mismatch", key, observed, expected))


def check_routes(npm, env):
    catalog = json.loads(subprocess.check_output(
        [BIN / "resolveProbe"], env=env, cwd=npm.parent / "project", timeout=30))
    raw = metadata(npm, env)
    if set(raw["configKeys"]) != catalog["options"].keys():
        raise AssertionError("Lean configuration key set differs from npm")
    if set(raw["aliasOrder"]) != catalog["aliases"].keys():
        raise AssertionError("alias set differs from npm")
    if list(SCENARIOS) != [r["path"] for r in catalog["routes"]]:
        raise AssertionError("missing or unordered smoke test entries")
    if catalog["commands"] != [r[1] for r in raw["docs"] if not r[0]]:
        raise AssertionError("top level catalog differs")
    check_load_all_commands(catalog, raw)
    for row, actual in zip(raw["docs"], catalog["routes"], strict=True):
        parent, name, _, _, flags, children, workspaces, implicit, _, skip = row
        path = (parent + " " + name).strip()
        expected = dict(path=path, handler=SCENARIOS[path].handler, children=children,
                        options=flags or [], workspaces=workspaces, ignoreImplicit=implicit,
                        validates=not skip)
        if expected != actual:
            raise AssertionError(f"{path} route: expected {expected}, got {actual}")
    return catalog, raw


def check_invocations(npm, binary, examples, count, group):
    rows = list(examples)
    pairs = [(p, ref) for p, ref, _, _ in rows]
    if len(pairs) != count or len(set(pairs)) != len(pairs):
        raise AssertionError(("command option coverage", group, len(pairs), len(set(pairs))))

    def check(item):
        i, (path, ref, case, route) = item
        a, b = pair("matrix-option", (f"{group}-{i}", (case, route)), npm, binary, isolated_env)
        compare_results(f"command flag {group} {path} {ref}: {case.args}", a, b)
        return a[0]

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        results = dict(zip(pairs, pool.map(check, enumerate(rows)), strict=True))
    successes = sum(code == 0 for code in results.values())
    print(f"Command options {group}: {len(rows)} paired CLI runs ({successes} successful, "
          f"{len(rows) - successes} matching nonzero exits).")
    return results


def check_option_matrix(npm, binary, raw):
    regular = check_invocations(npm, binary, option_examples(raw), 555, "regular")
    selected = check_invocations(npm, binary, workspace_examples(raw), 95, "workspace")
    targets = check_invocations(npm, binary, workspace_targets(raw), 4, "targets")
    if selected.keys() != {key for key in regular if key[1] in WORKSPACE_FLAGS}:
        raise AssertionError("workspace selection coverage differs from catalog")
    missing = {key: code for key, code in selected.items() if code}
    expected = {key: 254 if key[0] == "diff" else 1 for key in targets}
    if missing != expected or any(targets.values()):
        raise AssertionError(("workspace targets", missing, expected, targets))
    extra = check_invocations(npm, binary, option_targets(raw), 22, "extra")
    if extra.keys() != {key for key, code in regular.items() if code and key[1] not in WORKSPACE_FLAGS}:
        raise AssertionError("missing follow-up for failing command option")
    unsupported = {("deny-scripts", "allow-scripts-pending"), ("ci", "allow-scripts"),
                   ("install-ci-test", "allow-scripts")}
    if any(code != int(key in unsupported) for key, code in extra.items()):
        raise AssertionError(("unexpected follow-up status", extra))
    check_cached_search(npm, binary)
    return regular, selected, targets, extra


def render(catalog, raw, files, statuses, selected, targets, extra, dispatch):
    rows = catalog["routes"]
    leaves = [r for r in rows if r["handler"] is not None]
    aliases = catalog["aliases"]
    flags = {r[0]: r[1] for r in raw["flags"]}
    count = sum(len(r["options"]) for r in rows)
    lines = [
        "# 命令与选项覆盖表", "",
        f"固定上游 `{REVISION}`。运行 `python3 scripts/check_matrix.py --write` 通过校验后生成本表。"
        "默认差分只读本表，发现过期时失败。", "",
        f"- {len(catalog['commands'])} 个顶层命令、{len(rows) - len(catalog['commands'])} 个子命令、"
        f"{len(aliases)} 个别名。{len(leaves)} 个可执行路径共用 "
        f"{len({r['handler'] for r in leaves})} 个[处理分支](../Vnpm/CLI/Handler.lean)。",
        f"- {len(catalog['options'])} 个全局配置键，{len(flags)} 个帮助选项定义，"
        f"{count} 处命令选项引用。各命令仅列帮助声明的长选项，顺序与上游一致。"
        "同名局部选项按所在子命令区分。",
        f"- 在一次性导出与相同临时项目上运行 {len(rows)+len(aliases)} 组命令，"
        "包括两个父命令的无效子命令。别名使用相同参数。分别核对退出码、输出、文件和本地请求。"
        "凭据、浏览器及注册表均为测试替身。",
        f"- 原测列相对于 `test/lib/commands/`，共 {files} 个文件。"
        "套件列给出一个默认差分入口。映射只说明文件与命令的关系，各文件的原始测试在独立导出中另跑。",
        "- 工作区列按上游元数据标注，显式表示忽略隐式选择。"
        "[分派定理](../Vnpm/Proofs/Dispatch.lean)覆盖目录、帮助引用和实际运行分支的存在性。"
        "每行仅给出一个代表场景，未穷举全部参数组合或证明完整的行为等价。", "",
        "## 分派与回归入口", "",
        "| 路径 | 别名 | 分支 | 工作区 | 退出码 | 原测 | 套件 |",
        "| --- | --- | --- | --- | ---: | --- | --- |",
    ]
    for row in rows:
        path = row["path"]
        sample = SCENARIOS[path]
        names = " ".join(f"`{a}`" for a in raw["aliasOrder"] if aliases[a] == path)
        handler = f"`{sample.handler}`" if sample.handler else "选择子命令"
        ws = ("显式" if row["ignoreImplicit"] else "支持") if row["workspaces"] else "—"
        test = f"`{name}`" if (name := test_file(path)) else "见子命令"
        lines.append(f"| `{path}` | {names or '—'} | {handler} | {ws} | {sample.exit_code} "
                     f"| {test} | [{sample.suite}](../scripts/check_{sample.suite}.py) |")
    successes = sum(code == 0 for code in statuses.values())
    lines.extend(["", "## 帮助中声明的选项", "",
        f"按声明路径另执行 {len(statuses)} 对命令，逐项比较退出码、两个输出流、文件和本地请求。"
        f"其中 {successes} 对成功，{len(statuses)-successes} 对非零退出。每个选项独立使用该命令的临时示例项目。"
        "非零列列出两边退出码一致的选项，其余退出码均为 0。空白项目没有工作区，"
        "指定缺失工作区会覆盖错误路径。成功退出不能说明所有选项组合都生效。", "",
        "参数取值和项目见 [option_examples](../scripts/check_matrix.py)，"
        "另由 [check_options](../scripts/check_options.py) 验证解析后的值、警告与原始单词。", "",
        "| 路径 | 选项 | 非零退出 |", "| --- | --- | --- |"])
    for row in rows:
        opts = " ".join(f"`--{flags[ref]}`" for ref in row["options"])
        failures = " ".join(f"`--{flags[ref]}` → {statuses[row['path'], ref]}"
                            for ref in row["options"] if statuses[row["path"], ref] != 0)
        lines.append(f"| `{row['path']}` | {opts or '—'} | {failures or '—'} |")
    lines.extend(["", "## 已链接的工作区", "",
        f"用具备两个已安装子包和 v3 锁文件的项目重跑 {len(selected)} 对工作区选项。"
        "单选指定 fixture-a，多选启用全部工作区，包含根包时显式启用多选。"
        "下表给出实际退出码，破折号表示命令没有声明该选项。"
        f"另对非零项补齐目标后重跑 {len(targets)} 对，均成功。"
        "diff 的相对路径从每个子包解析，explain 需要已安装的查询对象。", "",
        "| 路径 | `--workspace` | `--workspaces` | `--include-workspace-root` |",
        "| --- | ---: | ---: | ---: |"])
    for row in rows:
        path = row["path"]
        if WORKSPACE_FLAGS.intersection(row["options"]):
            cells = [str(selected.get((path, ref), "—")) for ref in
                     ("workspace", "workspaces", "include-workspace-root")]
            lines.append(f"| `{path}` | " + " | ".join(cells) + " |")
    lines.extend(["", "## 其他非零选项的追加场景", "",
        f"保留前表的原输入和错误，再执行以下 {len(extra)} 对命令。"
        "按场景补齐本地依赖和全局目录、使用受控的编辑器和 shell、改用允许的子命令或切换参数。"
        "link 的 global 改为 false，search 的 offline 改为 false。另测 npm 与 vnpm 互写缓存后"
        "加 offline=true 检索，检查内容、请求数和缓存不变。"
        "ping 使用成功的回环响应，分别核对两个流的毫秒数并留存原文。", "",
        "deny-scripts 不支持单独列举待审条目。ci 和 install-ci-test 在项目模式下拒绝命令行"
        "脚本许可，全局模式下拒绝 ci 本身。这三项在追加场景中仍非零。", "",
        "| 命令 | 选项 | 初次退出 | 追加退出 |", "| --- | --- | ---: | ---: |"])
    for (path, ref), code in extra.items():
        lines.append(f"| `{path}` | `--{flags[ref]}` | {statuses[path, ref]} | {code} |")
    lines.extend(render_workspace_dispatch(dispatch))
    return "\n".join(lines) + "\n"


def check_matrix(npm, env, binary, *, write=False):
    files = check_sources()
    catalog, raw = check_routes(npm, env)
    rows = scenarios(catalog["aliases"])

    def check(item):
        index, (path, spelling) = item
        case, route = example(path, spelling)
        a, b = pair("matrix", (index, (case, route)), npm, binary, isolated_env)
        compare_results(f"command matrix {index}: {case.args}", a, b)
        if a[0] != SCENARIOS[path].exit_code:
            raise AssertionError(f"unexpected reference status for {case.args}: {a[:3]!r}")

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(check, enumerate(rows)))
    statuses = check_option_matrix(npm, binary, raw)
    dispatch = check_workspace_dispatch(npm, binary, catalog, rows)
    expected = render(catalog, raw, files, *statuses, dispatch).encode()
    if write:
        MATRIX.write_bytes(expected)
    if MATRIX.read_bytes() != expected:
        raise AssertionError("docs/COMMANDS.md differs from checked command coverage")
    print(f"Dispatch: {len(rows)} paths and aliases match npm, {files} upstream command files mapped.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true", help="regenerate docs/COMMANDS.md after verification")
    args = parser.parse_args()
    subprocess.run(["lake", "build", "vnpm", "resolveProbe"], cwd=ROOT, check=True)
    with tempfile.TemporaryDirectory(prefix="vnpm-matrix-") as directory:
        base = Path(directory)
        npm = base / "npm"
        export_reference(npm)
        local = shutil.copy2(BIN / "vnpm", npm / "bin/vnpm")
        check_matrix(npm, isolated_env(base), local, write=args.write)
