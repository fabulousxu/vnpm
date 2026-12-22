"""Inventory own exports and prototypes in the pinned workspace packages."""

import argparse
import json
from pathlib import Path
import subprocess
import tempfile

from check_matrix import check_connected
from reference import REVISION, ROOT, export_reference, isolated_env
from test_ports import guard

DEST = ROOT / "docs/WORKSPACES.md"
# Review links point to actual Lean modules and default differential suites.
# Entries describe semantics to investigate, not automatically proved equivalence.
PORTS = {
    "arborist": ("Runtime/Actual Runtime/Virtual Resolver/Ideal Resolver/Place Runtime/Unpack",
                 "actual ideal solve reify", "实际树、虚拟树、放置、解包。另见下方模型。"),
    "config": ("Runtime/Config Config/Layers Config/Auth Commands/Config Api/ConfigStore Api/ConfigLoad "
               "Api/ConfigSave Api/ConfigCredential Api/ConfigCatalog Api/ConfigProjection Api/ConfigSelection",
               "config options api_config", "配置对象、分层加载、校验和凭据、保存、类型与 191 个内置定义。"),
    "libnpmaccess": ("Registry/Access Commands/Access Api/Access Api/Transport Api/HttpReply",
                     "access api_membership api_registry", "七个权限库方法、查询回退、可见性、MFA、团队权限。"),
    "libnpmdiff": ("Runtime/Diff Commands/Diff Api/DiffSource Runtime/DiffInstalled Api/DiffFiles "
                   "Api/DiffCompare Api/DiffFormat", "diff diff_files diff_cli api_diff",
                   "异步比较入口、来源与授权、安装槽、归档对、文件筛选和补丁文本。"),
    "libnpmexec": ("Runtime/Exec Runtime/ExecInstall Commands/Exec Api/ExecLookup Api/ExecPolicy Api/ExecRun "
                   "Api/ExecLock Api/ExecMatch Api/ExecSearch Api/ExecCache Api/ExecJob Runtime/ApiExecJob",
                   "exec_command exec_sources exec_tty api_exec",
                   "异步执行入口、命令与来源、交互、锁与缓存安装、脚本预检和进程结果。"),
    "libnpmfund": ("Graph/Funding Commands/Fund Api/Funding Api/FundingTree Runtime/ApiFunding",
                   "fund api_values api_funding api_read", "出资信息、合法性、遍历、按名称查询及四个库函数。"),
    "libnpmorg": ("Registry/Membership Commands/Membership Api/Membership Api/Transport Api/HttpReply Api/Stream",
                  "membership api_membership api_registry", "组织成员、角色、列表和流式库调用。"),
    "libnpmpack": ("Archive/Pack Runtime/PackCommand Api/PackInput Api/Pack Api/PackSteps Api/PackRegistry "
                   "Api/PackDigest Api/PackReceipt Runtime/ApiGit Api/PackTrust Api/PackAttest",
                   "pack pack_cycle pack_registry api_pack api_pack_git api_git_prepare api_git_hosted",
                   "异步打包入口、来源策略、目录与 Git 钩子、归档、缓存、远端校验与输出。"),
    "libnpmpublish": ("Registry/Publish Commands/Publish Commands/Unpublish Api/Submission Api/PublishProof "
                      "Api/PublishBuild Api/Withdraw", "publish publish_cli unpublish api_publish",
                      "异步发布、暂存、来源证明和撤回。只在隔离环境中测试。"),
    "libnpmsearch": ("Registry/Search Commands/Search Api/Search Api/Stream",
                     "search api_registry", "查询、排序权重、筛选、库调用与逐项交付。"),
    "libnpmteam": ("Registry/Membership Commands/Membership Api/Membership Api/Transport Api/HttpReply Api/Stream",
                   "membership api_membership api_registry",
                   "团队和成员列表、变更。上游 edit 本身抛出未实现错误。"),
    "libnpmversion": ("Commands/Version Api/Version Api/Document Api/Hook", "version api_version api_git",
                      "版本库入口、清单与锁文件、Git 及生命周期脚本。"),
}
MODELS = {
    "Node": ("Graph/Tree Graph/Validity Graph/Bundle", "graph actual", "节点与路径、有效性、捆绑关系。"),
    "Link": ("Graph/Tree Runtime/Actual", "graph actual", "链接目标与路径，含继承自 Node 的成员。"),
    "Edge": ("Graph/Tree Graph/Dependency Graph/Validity", "graph", "边、来源、目标、满足性和问题分类。"),
    "Shrinkwrap": ("Lockfile/Load Lockfile/Rebuild Runtime/SaveLock", "lock lock_tree lock_save",
                   "锁文件读取、投影和写回。"),
    "PackageExtensions": ("Package/Extensions Resolver/ExtensionRules", "package_extensions",
                          "规则选择和包字段补充。"),
    "NpmExtension": ("Package/Transform Runtime/ExtensionModule", "module_install module_cycle",
                     "工程扩展经 Node 边界执行，仅用受控测试工程。"),
}

JS = r"""
const fs = require('node:fs')
const path = require('node:path')
const { EventEmitter } = require('node:events')
const keys = obj => Object.getOwnPropertyNames(obj).filter(k =>
  typeof obj === 'function' ? !['caller','arguments','prototype','length','name'].includes(k) : k !== 'constructor')
const descriptor = (object, k) => {
  const {get, set, value} = Object.getOwnPropertyDescriptor(object,k)
  if (get || set) return [get && 'get',set && 'set'].filter(Boolean).join('/')
  if (typeof value !== 'function') return typeof value
  const kind = value.constructor.name
  return kind === 'Function' && /^class\s/.test(Function.prototype.toString.call(value))
    ? 'Class' : kind
}
const inventory = obj => {
  const members = new Map()
  for (let current = obj.prototype; current && ![
    EventEmitter.prototype,Object.prototype,Function.prototype].includes(current);
    current = Object.getPrototypeOf(current)) {
    for (const key of keys(current)) {
      if (!members.has(key)) members.set(key,descriptor(current,key))
    }
  }
  const entries = keys(obj).sort().map(k => [k, descriptor(obj,k)])
  const kind = descriptor({root:obj},'root')
  return {kind, entries, members:[...members].sort(([a],[b])=>a<b?-1:a>b?1:0)}
}
const rows = {}
for (const name of fs.readdirSync('./workspaces').sort()) {
  const dir = path.resolve('workspaces', name)
  const pkg = require(dir+'/package.json')
  const obj = require(dir)
  const sub = {}
  for (const key of keys(obj).sort()) {
    const value = Object.getOwnPropertyDescriptor(obj,key).value
    if (value === obj || typeof value !== 'function') continue
    const info = inventory(value)
    if (info.entries.length || info.members.length) sub[key] = info
  }
  rows[name] = {name:pkg.name,version:pkg.version,entry:pkg.main,sub,...inventory(obj)}
}
if (require('./workspaces/arborist').Arborist !== require('./workspaces/arborist')) throw Error('alias')
process.stdout.write(JSON.stringify(rows))
"""


def inventory(npm, env):
    raw = subprocess.check_output(guard([], ["node", "--no-global-search-paths", "-e", JS]),
                                  cwd=npm, env=env, timeout=40)
    return json.loads(raw)


def links(mapping):
    modules, tests, summary = mapping
    result = []
    for module in modules.split():
        file = Path(f"Vnpm/{module}.lean")
        if not (ROOT / file).is_file():
            raise AssertionError(file)
        result.append(f"[{module}](../{file})")
    evidence = []
    for suite in tests.split():
        path = f"scripts/check_{suite}.py"
        evidence.append(f"[{suite}](../{path})")
    return f"{summary} {'、'.join(result)} | {'、'.join(evidence)}"


def group(rows):
    groups = {}
    for name, kind in rows:
        groups.setdefault(kind, []).append(f"`{name}`")
    return "。".join(kind+" 类型含 "+"、".join(names) for kind,names in sorted(groups.items())) or "无"


def render(packages):
    if set(packages) != set(PORTS) or set(packages["arborist"]["sub"]) != set(MODELS):
        raise AssertionError("unmapped workspace or Arborist model")
    lines = [
        "# 工作区公开接口核对", "",
        f"参考 npm 提交 `{REVISION}`。运行 `python3 scripts/check_workspace_api.py` 复查。"
        "实现或上游版本变更后人工核对映射，再用 `--write` 生成本页。", "",
        "检查在独立导出中加载每个包的 main，枚举字符串命名的自有属性、静态方法、访问器和项目原型成员。"
        "原型链到 Node EventEmitter、Object 或 Function 为止。排除标准函数元数据、构造器、符号键、"
        "运行时实例字段、深层导入和类型声明。Arborist.Arborist 与包入口是同一构造器，另有身份断言。", "",
        "**验收边界**。下表给出已有 Lean 行为和相关测试的查找入口。导出与列表一致只说明基线稳定。"
        "独立 JS 包调用、可变对象身份、事件监听、Promise、Stream 背压、错误对象和取消仍需逐接口验证。"
        "CLI 通过数与 JS 接口兼容数分开记录。", "",
        "| 工作区包 | 对应行为和源码 | 差分入口 |", "|---|---|---|",
    ]
    for name, ports in PORTS.items():
        pkg = packages[name]
        lines.append(f"| `{pkg['name']}@{pkg['version']}` | {links(ports)} |")
    lines += ["", "## Arborist 模型", "", "| 导出 | 对应行为和源码 | 差分入口 |", "|---|---|---|"]
    for model, ports in MODELS.items():
        lines.append(f"| `{model}` | {links(ports)} |")
    lines += ["", "## 入口和成员", ""]
    for name, data in packages.items():
        lines += [f"### {data['name']}", "", f"入口 `workspaces/{name}/{data['entry']}`，类型 `{data['kind']}`。", ""]
        for member, row in [("",data), *data["sub"].items()]:
            label = member or data["name"]
            if row["entries"]:
                lines += [f"- `{label}` 的自有成员。{group(row['entries'])}。"]
            if row["members"]:
                lines += [f"- `{label}` 的原型。{group(row['members'])}。"]
        if lines[-1]:
            lines.append("")
    return "\n".join(lines).rstrip()+"\n"


def check_workspace_api(npm, env, write=False):
    check_connected({suite for _, tests, _ in [*PORTS.values(), *MODELS.values()] for suite in tests.split()})
    data = inventory(npm, env)
    result = render(data)
    if write:
        DEST.write_text(result)
    if DEST.read_text() != result:
        raise AssertionError("docs/WORKSPACES.md differs from pinned library exports")
    count = sum(len(row["entries"]) + len(row["members"])
                for pkg in data.values() for row in [pkg, *pkg["sub"].values()])
    print(f"Workspace API inventory: {len(data)} entries and {count} member descriptors match the reference.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="vnpm-api-") as td:
        base = Path(td)
        npm = base / "npm"
        export_reference(npm)
        check_workspace_api(npm, isolated_env(base), args.write)
