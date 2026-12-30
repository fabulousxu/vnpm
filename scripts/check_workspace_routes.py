"""Cross-check workspace TAP routes against pinned tests and live adapter imports."""

import argparse
import ast
from collections import defaultdict
from functools import cache
import hashlib
import io
from itertools import groupby
import json
from pathlib import Path
import re
import subprocess
import tarfile
import tempfile

from reference import REVISION, ROOT, SOURCE
from upstream import WORKSPACE_PLANS


DEST = ROOT / "docs/WORKSPACE-ROUTES.md"
REGISTRY = "../../mock-registry/lib/index.js"
STAGING = "vnpm-adapter/workspaces"


@cache
def pinned():
    # Compare to Git objects, independently of the temporary development
    # dependencies and the files chosen by the two TAP drivers.
    raw = subprocess.check_output([
        "git", "--no-optional-locks", "-C", SOURCE, "archive", REVISION, "--",
        ":(glob)workspaces/*/test/**", ":(exclude,glob)workspaces/*/test/fixtures/**",
        ":(glob)workspaces/*/tap-snapshots/**",
    ])
    files = defaultdict(dict)
    with tarfile.open(fileobj=io.BytesIO(raw)) as tar:
        for member in tar:
            if member.isdir():
                continue
            root, name, path = member.name.split("/", 2)
            if root != "workspaces" or not member.isfile() or path in files[name]:
                raise AssertionError(("unexpected workspace test input", member.name))
            files[name][path] = hashlib.sha256(tar.extractfile(member).read()).hexdigest()
    return dict(files)


def library_routes(name, suite):
    """Keep repeated loads in order. Targets are relative to workspaces/."""
    table = defaultdict(list)
    for test, request in suite:
        if name == "libnpmpublish":
            entry = {"..": "lib/index.js", "../lib/provenance": "lib/provenance.js"}[request]
        elif name == "config":
            entry = request
        else:
            entry = request.removeprefix("../")
        table[test].append((request, f"{name}/{entry}"))
    if name == "libnpmdiff":
        table["test/tarball.js"].insert(0, ("pacote", "diff-fetch.cjs"))
    return dict(table)


def arborist_routes(imports):
    return {f"test/{name}.js": [(f"../lib/{x}.js", f"arborist/lib/{x}.js") for x in items]
            for name, items in imports.items()}


def check_plan(name, files, table):
    tests = {path for path in files if path.startswith("test/")}
    if set(table) != tests or len(tests) != WORKSPACE_PLANS[name]:
        raise AssertionError(("workspace test drift", name, tests - table.keys(), table.keys() - tests))
    snapshots = {f"tap-snapshots/{test}.test.cjs" for test in tests}
    if extra := set(files) - tests - snapshots:
        raise AssertionError(("orphan workspace snapshots", name, extra))
    for test, loads in table.items():
        if not loads:
            raise AssertionError(("missing adapter load", name, test))
        for request, entry in loads:
            path = ROOT / "workspaces" / entry
            if not request or not path.is_file() or not path.resolve().is_relative_to(ROOT / "workspaces"):
                raise AssertionError(("missing workspace adapter", name, test, entry))


def check_tap(report, paths):
    """Check identities as well as the top-level plan and preserve nested skips."""
    lines = report.splitlines()
    starts = [s.removeprefix(b"# Subtest: ").decode() for s in lines if s.startswith(b"# Subtest: ")]
    results = []
    for line in lines:
        if line.startswith((b"ok ", b"not ok ")):
            match = re.fullmatch(rb"ok ([0-9]+) - (.+?)(?: # time=[0-9]+(?:\.[0-9]+)?ms)?", line)
            if not match or int(match[1]) != len(results) + 1:
                raise AssertionError(("invalid workspace TAP file result", line))
            results.append(match[2].decode())
    plans = [line for line in lines if line.startswith(b"1..")]
    if (plans != [f"1..{len(paths)}".encode()] or starts != results or
            len(set(paths)) != len(paths) or sorted(paths) != sorted(results)):
        raise AssertionError(("workspace TAP file mismatch", plans, starts, results, paths))


def observed_routes(workspace, report, calls, table, added, mirrors=(), registry_loads=0):
    name = workspace.name
    tests = {test: f"{STAGING}/{name}/{test}" if test in mirrors else test for test in table}
    if not set(mirrors) <= table.keys():
        raise AssertionError(("orphan mirror", name, mirrors))
    paths = [str(workspace / path) if name == "arborist" and test not in mirrors else path
             for test, path in tests.items()]
    check_tap(report, [*paths, *added])
    observed = defaultdict(list)
    for call in calls:
        # Every retained path must first match a declared relative adapter
        # and its exact absolute location in this run's staging directory.
        entry = Path(call["adapter"]).relative_to(workspace / STAGING).as_posix()
        observed[call["test"]].append((call["request"], entry))
    expected = {tests[test]: loads for test, loads in table.items()}
    if registry_loads:
        expected[REGISTRY] = [("@npmcli/arborist", "arborist/lib/index.js")] * registry_loads
    if observed != expected:
        bad = sorted(test for test in observed.keys() | expected.keys()
                     if observed.get(test) != expected.get(test))
        raise AssertionError(("workspace import identity or order", name, bad))
    return {test: observed[owner] for test, owner in tests.items()}


def record_routes(workspace, report, calls, table, added, before, *, mirrors=(), registry_loads=0):
    """Called only after the original checks have succeeded in the live TAP driver."""
    name = workspace.name
    files = pinned()[name]
    check_plan(name, files, table)
    if not files.items() <= before.items():
        raise AssertionError(("workspace test or snapshot differs from Git", name))
    tests = observed_routes(workspace, report, calls, table, added, mirrors, registry_loads)
    # Do not retain temporary directories, arbitrary test output or the
    # process environment. Keep per-test load identities and input digests.
    result = {
        "revision": REVISION, "workspace": name, "inputs": files, "loads": tests,
        "mockRegistryImports": registry_loads, "mirrors": sorted(mirrors),
        "supplementary": sorted(added), "tapSHA256": hashlib.sha256(report).hexdigest(),
    }
    parent = ROOT / ".lake/build/differential"
    parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile("w", prefix=f"routes-{name}-", suffix=".json",
                                     dir=parent, delete=False) as out:
        json.dump(result, out, ensure_ascii=False, indent=2, sort_keys=True)
        out.write("\n")
    print(f"Workspace routes: {name}, {len(tests)} pinned TAP files, "
          f"{sum(map(len, tests.values()))} direct imports. Report: {out.name}", flush=True)


def check_drivers(program, names):
    """Catch removal of a package even when both TAP scripts remain connected."""
    main = next(f for f in ast.parse(program).body if isinstance(f, ast.FunctionDef) and f.name == "main")
    drivers = {"scripts/api_tap.py": sorted(names), "scripts/api_arb_tap.py": []}
    found = {}
    for node in ast.walk(main):
        if not isinstance(node, ast.Call) or ast.unparse(node.func) != "subprocess.run":
            continue
        if not node.args or not isinstance(node.args[0], ast.List) or len(node.args[0].elts) < 2:
            continue
        exe, path, *args = node.args[0].elts
        if (not isinstance(path, ast.BinOp) or not isinstance(path.op, ast.Div) or
                not isinstance(path.right, ast.Constant) or path.right.value not in drivers):
            continue
        name = path.right.value
        if (name in found or ast.unparse(exe) != "sys.executable" or ast.unparse(path.left) != "ROOT" or
                not any(k.arg == "check" and ast.literal_eval(k.value) is True for k in node.keywords)):
            raise AssertionError(("unexpected workspace driver call", name))
        found[name] = sorted(ast.literal_eval(arg) for arg in args)
    if found != drivers:
        raise AssertionError(("workspace driver drift", found, drivers))


# Paths are relative to workspaces/<name>/test. Notes record what an
# injection can establish, not a claim that every optional mock was hit.
BOUNDARIES = {
    "arborist": "普通入口直接转接。镜像保留原件字节及相对目录，拒绝回退到原版 lib。",
    "config": "按已解析的 lib 路径转接，ci-info 映射到适配层。测试与实现共享核对过的 node-gyp。",
    "libnpmaccess": "七个方法经同一入口，原测使用 mock-registry。",
    "libnpmdiff": "区分 tarball 的 pacote 替身和 untar 的原版夹具读取。",
    "libnpmexec": "同时处理 setup 夹具和测试本身的 t.mock，保留原测试单独加载的外部执行器。",
    "libnpmfund": "原测通过 index 取得函数，入口加载记录无法区分每个函数的调用次数。",
    "libnpmorg": "保留原测的 tnock 请求替身。",
    "libnpmpack": "保留 tnock 和本地 Git 夹具，签名材料取自固定导出。",
    "libnpmpublish": "将 sigstore 与 proc-log 的 mock 键指向对应适配文件，保留原测模拟服务。",
    "libnpmsearch": "tnock 配合搜索接口。返回流、错误和中断另见工作区专项。",
    "libnpmteam": "保留原测的 tnock 请求替身。",
    "libnpmversion": "require-inject 的 Git、脚本及日志键映射到适配层，同时校验覆盖率映射。",
}
NOTES = {
    "arborist": {
        "arborist/rebuild": "脚本及归档回调，逐行核对嵌套 TAP",
        "arborist/reify": "归档和文件回调，逐行核对嵌套 TAP",
        "arborist/build-ideal-tree": "pacote.extract 注入，逐行核对嵌套 TAP",
        "arborist/load-actual": "tree-check 注入",
        "arborist/reify-patch": "run-script 注入",
        "isolated-mode": "逐行核对嵌套 TAP",
    },
    "libnpmdiff": {"tarball": "另接 pacote", "untar": "原版 pacote 读夹具"},
    "libnpmexec": {"index": "setup", "local": "setup", "prompt": "setup 与 chdir",
                   "registry": "setup", "run-script": "保留原测的外部 runner"},
}


def load_links(name, loads):
    links = []
    for (_, target), repeat in groupby(loads):
        n = len(list(repeat))
        short = target.removeprefix(name + "/lib/")
        links.append(f"[`{short}`](../workspaces/{target})" + (f" ×{n}" if n > 1 else ""))
    return " → ".join(links)


def render(tables, files, mirrors, consumers, public):
    total = sum(map(len, tables.values()))
    snapshots = sum(map(len, files.values())) - total
    imports = sum(len(items) for group in tables.values() for items in group.values())
    rows = [
        "# 工作区原测加载清单", "",
        f"上游固定提交 `{REVISION}`。{len(tables)} 个产品工作区共 {total} 份原测、"
        f"{snapshots} 份快照。按原测进程分组有 {imports} 次预期加载记录，含 libnpmdiff 单独转接的 "
        "pacote。mock-registry 自身的构造器加载、补测和树夹具复测单独核验。", "",
        "在 vnpm 根运行 `python3 scripts/check_workspace_routes.py`。脚本从固定 Git 对象读取 "
        "workspaces 下的 test 和 tap-snapshots，夹具目录由现有驱动另验。核对 TAP 计划、"
        "文件集合、适配入口、默认差分传参及本表。需更新时先审阅路由再加 `--write`。"
        "这项静态检查不执行 npm 或 vnpm。", "",
        "## 实测证据", "",
        "1. [库驱动](../scripts/api_tap.py)和 [Arborist 驱动](../scripts/api_arb_tap.py)在临时导出"
        "中运行原测。全部既有检查通过后，[加载核对](../scripts/check_workspace_routes.py)"
        "检查本次顶层 TAP 的名称、计划、编号与结果，再按原测核对导入记录。测试与快照的摘要须匹配固定版本。"
        "每包写入独立的 `.lake/build/differential/routes-*.json`，路径随该次运行打印。"
        "不能合并不同批次的旧报告来判断本轮是否通过。",
        "2. [转接器](../scripts/js/api-tap.cjs)按来源进程、模块路径及 mock 机制选择目标。"
        "[配置库](../scripts/js/config-tap.cjs)和[执行库](../scripts/js/exec-tap.cjs)有专门的解析规则。"
        "导入次序按单个文件核验，同一文件的连续相同目标合并显示。快照列表示上游有对应文件，"
        "并不表示每次运行均执行了其中每条断言。",
        f"3. Arborist 有 {len(mirrors)} 份镜像、{len(public)} 份按进程核对公共方法语句次数。"
        f"另有 {len(consumers)} 份[树消费复测](../scripts/api_arb_trees.py)，首次保留原版夹具加载器，"
        "复测用 vnpm 生成树并核对实际命中。JS 入口已加载不能推出每一条路径都经过 Lean。"
        "行为和导出证据见[工作区接口](WORKSPACES.md)。", "",
    ]
    for name, table in sorted(tables.items()):
        rows.extend([f"## {name}", "", BOUNDARIES[name], "",
                     f"原测相对于 `workspaces/{name}/`。", "",
                     "| 原测 | vnpm 目标，按记录顺序 | 快照 | 额外核对或边界 |",
                     "| --- | --- | --- | --- |"])
        for file, loads in sorted(table.items()):
            stem = file.removeprefix("test/").removesuffix(".js")
            notes = []
            if name == "arborist":
                if stem in mirrors:
                    notes.append("镜像")
                if stem in consumers:
                    notes.append("原版树与 vnpm 树分跑")
                if file in public:
                    notes.append(f"按进程核对 {public[file][1]} 次调用")
            if label := NOTES.get(name, {}).get(stem):
                notes.append(label)
            snapshot = "有" if f"tap-snapshots/{file}.test.cjs" in files[name] else "—"
            rows.append(f"| `{file}` | {load_links(name, loads)} | {snapshot} | {'，'.join(notes) or '—'} |")
        rows.append("")
    rows.extend([
        "## 业务决策和运行时边界", "",
        "- [Edge.spec](../workspaces/arborist/lib/edge.js) 按 [Lean 决策树](../Vnpm/Api/ArbEdge.lean)"
        "选择覆盖值、星号、同名和 `$` 引用的分支，确定依赖组优先级及根包到当前包的回退。"
        "JS 仍负责读取活对象并传递异常。[专项对照](../scripts/js/arb-edge-spec.cjs)记录多次 getter 的先后。",
        "- [OverrideSet](../workspaces/arborist/lib/override-set.js) 由 [Lean](../Vnpm/Api/ArbOverrides.lean)"
        "决定规则的匹配条件、来源解释、可见性、结构比较和冲突选择。"
        "JS 依次读取 Lean 选定的字段，保留迭代器、对象身份和递归调用的原始返回值。"
        "参见[选择轨迹](../scripts/js/arb-override-select.cjs)与[对象和回调](../scripts/js/arb-overrides.cjs)。",
        "- [保存清单](../workspaces/arb-reify-save.cjs) 按 [Lean](../Vnpm/Api/ArbReifySave.lean)"
        "生成的分组计划依次执行请求。全量更新独占一组。其余情况先应用新增包，再读取当时的更新名称，"
        "最后合入显式请求的来源。Lean 依次安排来源选择、版本范围、依赖组赋值和保存时的字段读取。"
        "显式保存分别读取 `saveType` 决定分支、赋值目标和清理条件，后一次读取失败保留已发生的内存修改。"
        "JS 负责读取活对象、保留对象身份、遍历边、就地赋值及文件 I/O。"
        "[保存专项](../scripts/js/arb-reify-save.cjs)核对动态读序、中断和写盘结果。",
        "",
    ])
    return "\n".join(rows)


def inventory():
    # The live TAP drivers import record_routes. Import their declarations
    # only in this standalone inventory, never while initializing a driver.
    import api_tap
    import api_arb_tap
    from api_arb_trees import CONSUMERS

    check_drivers((ROOT / "scripts/differential.py").read_text(), api_tap.SUITES)
    tables = {name: library_routes(name, suite) for name, suite in api_tap.SUITES.items()}
    tables["arborist"] = arborist_routes(api_arb_tap.IMPORTS)
    files = pinned()
    if tables.keys() != files.keys() or tables.keys() != BOUNDARIES.keys():
        raise AssertionError(("workspace package drift", tables.keys(), files.keys(), BOUNDARIES.keys()))
    for name, table in tables.items():
        check_plan(name, files[name], table)
        if not {f"test/{k}.js" for k in NOTES.get(name, {})} <= table.keys():
            raise AssertionError(("orphan mock note", name))
    if (not (api_arb_tap.MIRROR | CONSUMERS.keys()) <= api_arb_tap.IMPORTS.keys() or
            not api_arb_tap.PUBLIC.keys() <= tables["arborist"].keys()):
        raise AssertionError("unmapped Arborist transfer")
    return render(tables, files, api_arb_tap.MIRROR, CONSUMERS, api_arb_tap.PUBLIC)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    result = inventory()
    if args.write:
        DEST.write_text(result)
    if DEST.read_text() != result:
        raise AssertionError("docs/WORKSPACE-ROUTES.md differs from workspace routes")
    print("Workspace TAP inputs and declared routes agree with the Git baseline (static check only).")
