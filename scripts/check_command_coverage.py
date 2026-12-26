"""Workspace dispatch before command execution, including undeclared options.

The keys below are TAP titles in the pinned npm sources.  They connect these
CLI observations to the original tests without counting the latter as run.
"""

from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
import json
from pathlib import Path
import subprocess
import tempfile

from check_cli import Case, fixture, snapshot, worker_count
from check_ls import files
from offline_pair import pair
from reference import REVISION, SOURCE, isolated_env


GLOBAL = "workspaces in global mode"
EXPLICIT = "explicit workspace rejection"
IMPLICIT = "implicit workspace rejection"
CONFIG = "config ignores workspaces"
IGNORED = "implicit workspace accept"
CONFLICT = "--no-workspaces with --workspace"
MISSING = "no subcommand provided"
UNKNOWN = "unknown subcommand"
USAGE = "subcommand help with --usage"
RUN = "command with workspaces support"
LIFECYCLE = "create a lifecycle command"
UNKNOWN_FLAG = "flags() throws error for unknown flags"

UNSUPPORTED = b"npm error code ENOWORKSPACES\nnpm error This command does not support workspaces.\n"
BAD_USAGE = b"npm error code EUSAGE\n"
CHILD = "project/packages/a"
EVENTS = {"start", "stop", "restart", "test"}


@dataclass(frozen=True)
class Group:
    count: int
    scope: str
    error: bytes = b""
    source: str = "npm.js"


@dataclass(frozen=True)
class Probe:
    title: str
    case: Case
    event: str | None = None
    expected: tuple[int, bytes, bytes] | None = None


GROUPS = {
    GLOBAL: Group(133, "全部可执行路径及别名，`--global --workspaces` 先报全局模式错误",
                  b"npm error Workspaces not supported for global packages\n"),
    EXPLICIT: Group(44, "不支持工作区的路径及别名，显式选择子包时报 `ENOWORKSPACES`", UNSUPPORTED),
    IMPLICIT: Group(12, "子包内隐式选择被拒绝的 11 个拼写，另测 `team` 在子包内显式选择", UNSUPPORTED),
    CONFIG: Group(1, "`config --workspaces` 报 `ENOWORKSPACES`", UNSUPPORTED, "commands/config.js"),
    IGNORED: Group(1, "子包内 `org` 忽略隐式选择，缺少操作时报 `EUSAGE`", BAD_USAGE),
    CONFLICT: Group(3, "`run`、`stage`、`trust` 参数冲突，后两者同时请求帮助",
                    b"npm error Cannot use --no-workspaces and --workspace at the same time\n"),
    MISSING: Group(2, "全局模式与工作区并用时，父命令缺少子命令先报用法错误", BAD_USAGE),
    UNKNOWN: Group(2, "同样组合下，父命令先报告未知子命令",
                   BAD_USAGE + b"npm error\nnpm error Unknown subcommand: unknown-subcommand\n"),
    USAGE: Group(13, "同样组合下，两个父命令和 11 个子命令优先显示帮助"),
    RUN: Group(8, "`run test` 及 3 个别名分别按路径和当前目录选择子包"),
    LIFECYCLE: Group(12, "`restart`、`start`、`stop`、`test`、`t`、`tst` 同样选择子包",
                     source="lifecycle-cmd.js"),
}


def query_error(title, mode="", silent=False):
    # lib/commands/query.js sets json in the constructor. BaseCmd has
    # already rejected conflicting flags before this assignment, while
    # npm.js checks global workspaces and unknown flags afterwards.
    code = "EUNKNOWNCONFIG" if title == UNKNOWN_FLAG else ""
    message = {
        CONFLICT: "Cannot use --no-workspaces and --workspace at the same time",
        GLOBAL: "Workspaces not supported for global packages",
        UNKNOWN_FLAG: "Unknown cli flag:\n  - --unknown-opt\nRun `npm help config` for supported options.",
    }[title]
    out = b""
    if title != CONFLICT or mode == "--json":
        detail = {"code": code} if code else {}
        detail.update(summary=message, detail="")
        out = (json.dumps({"error": detail}, indent=2) + "\n").encode()
    lines = ([f"code {code}"] if code else []) + message.splitlines()
    lines.append("Log files were not written due to the config logs-max=0")
    err = b"" if silent else "".join(f"npm error {s}\n" for s in lines).encode()
    return 1, out, err


def query_cases(project):
    for title, args in (
        (CONFLICT, "--no-workspaces --workspace=a"),
        (CONFLICT, "--no-workspaces --workspace=a --usage"),
        (GLOBAL, "--global --workspace=a"),
        (GLOBAL, "--global --workspaces --silent"),
        (GLOBAL, "--unknown-opt --global --workspaces"),
        (UNKNOWN_FLAG, "--unknown-opt"),
    ):
        for mode in ("", "--json", "--no-json"):
            case = Case(f"query {args} {mode}".rstrip(), files=project, env={"UV_THREADPOOL_SIZE": "1"})
            yield Probe(title, case, expected=query_error(title, mode, "--silent" in args.split()))


def cases(routes, spellings):
    # LifecycleCmd delegates to run. These four commands accept workspace
    # selection even though they do not advertise it in their own help.
    undeclared = {p for p, row in routes.items() if row["workspaces"] and "workspace" not in row["options"]}
    if undeclared != EVENTS:
        raise AssertionError(("undeclared workspace support", undeclared))
    scripts = {event: 'echo "$npm_lifecycle_event" >> selected' for event in sorted(EVENTS)}
    package = dict(version="1.0.0", private=True, scripts=scripts)
    project = files({"": dict(package, name="root", workspaces=["./packages/*"]),
                     "packages/a": dict(package, name="a"), "packages/b": dict(package, name="b")})

    def sample(title, command, cwd="project", event=None, expected=None):
        env = {"UV_THREADPOOL_SIZE": "1"}
        if command.split()[0] in {"publish", "stage", "unpublish", "deprecate", "undeprecate"}:
            env.update(npm_config_dry_run="true", npm_config_ignore_scripts="true")
        return Probe(title, Case(command, cwd, files=project, env=env), event, expected)

    both = " --global --workspaces"
    select = " --workspace=./packages/a"
    conflict = " --no-workspaces --workspace=a"
    for path, spelling in spellings:
        row = routes[path]
        if row["children"] or " " in path:
            yield sample(USAGE, spelling + " --usage" + both)
        if row["children"]:
            yield sample(MISSING, spelling + both)
            yield sample(UNKNOWN, spelling + " unknown-subcommand" + both)
            yield sample(CONFLICT, spelling + conflict + " --usage")
            continue
        yield sample(GLOBAL, spelling + both, expected=query_error(GLOBAL) if path == "query" else None)
        if not row["workspaces"]:
            yield sample(EXPLICIT, spelling + select)
            if not row["ignoreImplicit"]:
                yield sample(IMPLICIT, spelling, CHILD)
        if path == "run" or path in undeclared:
            title, event = (RUN, "test") if path == "run" else (LIFECYCLE, path)
            command = spelling + (" test" if path == "run" else "") + " --silent"
            yield sample(title, command + select, event=event)
            yield sample(title, command, CHILD, event)
    yield sample(CONFIG, "config --workspaces")
    yield sample(CONFLICT, "run" + conflict)
    yield sample(IMPLICIT, "team" + select, CHILD)
    yield sample(IGNORED, "org", CHILD)


def check_sources():
    sources = {}
    titles = {title: group.source for title, group in GROUPS.items()}
    titles[UNKNOWN_FLAG] = "base-cmd.js"
    for title, source in titles.items():
        if source not in sources:
            sources[source] = subprocess.check_output([
                "git", "--no-optional-locks", "-C", SOURCE, "show",
                f"{REVISION}:test/lib/{source}"], text=True)
        if sources[source].count(f"t.test('{title}',") != 1:
            raise AssertionError(("missing or ambiguous upstream TAP case", source, title))


def check_workspace_dispatch(npm, binary, catalog, spellings):
    check_sources()
    rows = list(cases({row["path"]: row for row in catalog["routes"]}, spellings))
    counts = Counter(row.title for row in rows)
    if counts != {title: group.count for title, group in GROUPS.items()}:
        raise AssertionError(("workspace dispatch coverage", counts))
    query = list(query_cases(rows[0].case.files))
    if Counter(row.title for row in query) != {CONFLICT: 6, GLOBAL: 9, UNKNOWN_FLAG: 3}:
        raise AssertionError("incomplete query error coverage")
    if len({(row.case.args, row.case.cwd) for row in rows + query}) != len(rows) + len(query):
        raise AssertionError("duplicate workspace dispatch case")
    # Every case starts with the same tree, including both possible cwd values.
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        fixture(rows[0].case, Path(tmp), isolated_env)
        before = snapshot(Path(tmp))

    def check(item):
        i, row = item
        case = row.case
        a, b = pair(npm, binary, isolated_env, case, i, stdin=subprocess.DEVNULL)
        label = row.title, case.cwd, case.args
        if a != b:
            raise AssertionError((label, a, b))
        code, out, err, after = a
        if row.expected is not None:
            if a[:3] != row.expected:
                raise AssertionError((label, row.expected, a[:3]))
        elif error := GROUPS[row.title].error:
            if code != 1 or out or not err.startswith(error):
                raise AssertionError((label, a[:3]))
            if error.startswith(BAD_USAGE) and b"npm error Usage:\n" not in err:
                raise AssertionError((label, a[:3]))
        elif code or err:
            raise AssertionError((label, a[:3]))
        elif row.event:
            # The controlled script appends once. A run at the root, in the
            # sibling or twice in a would leave a different trace.
            trace = after.pop(CHILD + "/selected", None)
            if out or not trace or trace[0] != "file" or trace[2] != (row.event + "\n").encode():
                raise AssertionError((label, out, trace))
        elif ("\nUsage:\nnpm " + case.args.split(" --")[0]).encode() not in out:
            raise AssertionError((label, out))
        if after != before:
            raise AssertionError((label, "unexpected filesystem change", before, after))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(check, enumerate(rows + query)))
    print(f"Workspace dispatch: {len(rows)} offline CLI pairs match across {len(counts)} TAP titles.")
    print(f"Query: {len(query)} additional paired checks for JSON error timing.")
    return counts, len(query)


def render_workspace_dispatch(dispatch):
    counts, query_count = dispatch
    return [
        "", "## 工作区分派与错误顺序", "",
        f"[离线差分](../scripts/check_command_coverage.py)另执行 {sum(counts.values())} 对命令，逐字节比较两个输出流，"
        "核对退出状态和文件树。受控脚本只在选中的子包写一次事件名，其余场景的文件树须与初始状态相同。"
        "四个生命周期命令支持工作区选择，但帮助未声明 `--workspace`，故在此单列。", "",
        "原测名按固定提交的 `test/lib/` 源码核对，仅作场景索引。表中计数是新增 CLI 对照，"
        "不计作执行上游 TAP。隐式选择只覆盖所列分支。", "",
        "| 上游文件 | 原测名 | 对数 | 检查范围 |", "| --- | --- | ---: | --- |",
        *(f"| `{group.source}` | `{title}` | {counts[title]} | {group.scope} |"
          for title, group in GROUPS.items()),
        "", "## query 错误的 JSON 输出时机", "",
        f"在上表之外，另测 {query_count} 对 `query` 命令。每个场景分别省略 JSON 参数、传入 `--json` 和 `--no-json`。"
        "对照上表的工作区冲突、全局模式原测和 `base-cmd.js` 的 "
        f"`{UNKNOWN_FLAG}`，同时核对两个输出流的完整字节、退出码及文件树。", "",
        "- `--no-workspaces --workspace=a` 在命令构造完成前报错，即使有 `--usage` 也一样。只有显式启用 JSON 才输出错误对象。",
        "- 构造完成后，`query` 开启 JSON。全局模式选择子包或所有工作区都报错，优先于未知选项。"
        "`--silent` 只关闭标准错误流。",
        "- 未知选项单独触发 `EUNKNOWNCONFIG`，即使传入 `--no-json` 也输出 JSON 错误。",
    ]
