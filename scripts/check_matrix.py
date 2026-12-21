"""Dispatch and argument evidence against the fixed npm export.

The smoke scenarios are representative entry points. They are not a claim
that all combinations of the help flags work. The linked command suites
remain mandatory and run separately.
"""
import argparse
import ast
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
import json
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile

from check_cli import worker_count
from check_fund import viewer_case
from check_registry_cli import pair
from mock_registry import Reply, compare_results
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
    for row, actual in zip(raw["docs"], catalog["routes"], strict=True):
        parent, name, _, _, flags, children, workspaces, implicit, _, skip = row
        path = (parent + " " + name).strip()
        expected = dict(path=path, handler=SCENARIOS[path].handler, children=children,
                        options=flags or [], workspaces=workspaces, ignoreImplicit=implicit,
                        validates=not skip)
        if expected != actual:
            raise AssertionError(f"{path} route: expected {expected}, got {actual}")
    return catalog, raw


def render(catalog, raw, files):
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
    lines.extend(["", "## 帮助中声明的选项", "", "| 路径 | 选项 |", "| --- | --- |"])
    for row in rows:
        opts = " ".join(f"`--{flags[ref]}`" for ref in row["options"])
        lines.append(f"| `{row['path']}` | {opts or '—'} |")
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
    expected = render(catalog, raw, files).encode()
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
