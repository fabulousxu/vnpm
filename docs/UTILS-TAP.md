# 根工具函数原测

[专项入口](../scripts/check_utils_tap.py)单独检查安装脚本策略写入、安装结果摘要、依赖解释和两种 SBOM 生成器。它补充[根 CLI 原测总账](ROOT-LEDGER.md)及日常差分，原来的测试入口保持独立。

## 运行和产物

需要[上游地图](UPSTREAM.md)中的固定提交、本地开发依赖和 Linux 回环环境。在 vnpm 根目录运行以下命令。

```sh
lake build
lake build dataProbe
bash scripts/loopback.sh python3 -B scripts/check_utils_tap.py
```

入口复用一次 [full_reference](../scripts/upstream.py) 的独立导出，按 Git 对象检查原测、相关实现、模式和快照。各专项使用独立的 HOME、缓存、前缀、配置和临时目录。每项结束后重新校验文件与符号链接。程序启动时打印本轮的 `.lake/build/utils-tap.*/` 路径，保留输入摘要、原始输出、退出状态、跨语言输入与返回值。每次使用新目录。导出副本随运行结束清理。

## 安装脚本策略写入

[调用采集器](../scripts/js/approval-writer-tap.cjs)只观察原测直接导入的函数。先以原环境运行 `test/lib/utils/allow-scripts-writer.js`，再运行带调用记录的同一文件，保留 JS 原函数的返回结果。两份 TAP 都须完成 66 个子测的 128 条断言，排除计时后逐字一致。[调用对照](../scripts/check_writer_tap.py)按源码行和方法名核对 90 次调用的次序，再把参数交给 [Lean 探针](../Tests/ApprovalProbe.lean)。原测标题和期望结果不进入这批 Lean 输入。

2026-12-26 在 Linux 上复核固定的 npm `7acc37758c66bd6c7fb04d80e21b61c2e886a71a`，用 [editPackage](../Vnpm/Lifecycle/Approval.lean) 直接对照包级写入器的 90 次调用全部一致，实参保存在 `writer/package-inputs.json`。另保留 CLI 先分组再写入的独立对照，其中 89 次调用的输出一致。余下一次位于第 45 个子测、第 538 行。输入是没有可信包名的远程归档以及已有的同地址拒绝项。两侧均保留原策略且变更为空。JS 写入工具会返回版本拒绝警告，Lean 的 [group 和 update](../Vnpm/Lifecycle/Approval.lean)在形成待写入组之前排除无可信名称的节点，写入器警告为空。命令层另有分组诊断。这项差异发生在 CLI 分组路径，不能直接推断整个 CLI 的输出。程序逐字检查两边的结果，将差异写入 `writer/differences.json`。差异消失、改变或新增时均须复核。

为确认第 45 项的实际行为，[命令对照](../scripts/check_writer_tap.py)还用[原始命令的两个方法](../scripts/js/approval-groups.cjs)先运行 `groupByPackage` 再运行 `writePolicyChanges`，只提供配置、临时清单和摘要接收器。以同一批节点调用 Lean 的 `group` 与 `update`。逐组核对键、成员数、分组诊断、写入变更摘要、写入诊断和最终策略（含键顺序）。原测 58 次写入和 16 组混合顺序、重名、多版本及空名称输入全部一致。第 45 项中两侧分组都给出 `skipping pkg: no trusted identity for policy key`，都保留原策略。此处仅复核选出节点之后的处理。

JS 允许向两个键函数传入 `null`，探针将其投影为没有来源的节点。单版本键判断使用该原测涉及的同名包作为上下文。针对这些边界和原测专有断言，以[逐项证据](../scripts/root_evidence/utils.json)的范围说明为准。常规[数据对照](../scripts/check_approval_writer.py)另有 66 组 71 条构造输入和 218 条补充输入，包含重复写入、版本顺序与作用域包。

## 安装结果摘要

[reify-output 对照](../scripts/check_reify_output_tap.py)先跑原测，再通过[观测器](../scripts/js/reify-output-tap.cjs)记录原函数的实参、事件和退出码。两次 TAP 都须完成 32 个命名节点、164 个匿名节点和 198 条断言。只在比较两份 TAP 时消除计时后缀。对照每次输出时，向 Lean 提供原函数读到的毫秒差值，保留真实显示时间。

2026-12-26 在同一提交比对了全部 190 次调用。[探针](../Tests/ReifyOutputProbe.lean)收到的输入不含事件结果、快照或标题。原测的文本、两空格 JSON、按行带标题的警告、退出码和增删改访问次序均与 Lean 结果一致。`reify-output/calls.jsonl` 保留原始 proc-log 事件，`expected.json` 给出由事件构成的预期文本和访问顺序。该顺序核对不涉及 CLI 的详细日志过滤。

- 164 个快照覆盖增、删、改、审计计数各 0 至 2 的 162 种安装组合，以及额外两种 audit 输出。原测里的未知操作在转为闭合的 Lean 操作类型时忽略。简化的审计对象只有部分字段，JSON 分支使用 [jsonWith](../Vnpm/Install/QuickAudit.lean) 传入原测对象及其元数据。生产入口分别传入 `Report.json` 和 `Report.metadata`。两者共享字段选择和待审核列表写入逻辑。
- 库存查询由原测给定，直接依赖构成独立资助图。普通安装的错误报告被适配为没有报告。原测内两组以 JSON 布尔值命名的退出码测试都未把该参数传给被测函数。实际安装和审计命令的错误、模式与报告另见[命令差分](../scripts/check_quick_audit.py)。
- 安装脚本清单来自原测，警告和 JSON 调用实际的 [InstallScriptsLog](../Vnpm/CLI/InstallScriptsLog.lean)。此项不执行脚本，也不验证选包流程。

[QuickAudit 证明](../Vnpm/Proofs/QuickAudit.lean)中的 `audit_with_pending` 与 `pending_preserved` 证明生产 JSON 保留选择的审计内容及非空脚本列表。这两个定理与 `no_finding_data`、`repair_details` 的 `#print axioms` 只报告 `propext`、`Classical.choice`、`Quot.sound`。

## 依赖解释

[解释对照](../scripts/check_explain_tap.py)保留原版与观测版两次 TAP，逐行核验标题、计划和断言。原测有 84 份快照和 7 次报告文件相等断言。[调用记录](../scripts/js/explain-tap.cjs)中的输入交由 [Lean 探针](../Tests/ExplainErrors.lean)处理。每条结果与原始解释逐字比较，保留颜色、深度及省略号。

- `explain-dep.js` 的 49 次调用含 11 组节点及 5 次额外调用。跨进程传递环形 JS 对象时，每条路径中每个对象展开至多三次。这个边界适用于原测的两种循环方向。另有共享子节点和深度限制的 Lean 测试。
- `explain-eresolve.js` 的 28 次调用包含 14 份报告，逐项对照解释文字和报告文件。其余 14 次分别检查彩色深度 2、无色深度 6 的冲突说明。这些测试直接使用原测的冲突对象，不验证依赖解析器如何构造冲突。

## SBOM

[SBOM 驱动](../scripts/check_sbom_tap.py)依次运行原测、记录版和 Lean 回放版。它通过[节点投影](../scripts/js/sbom-tap.cjs)保留原测的重复对象、链接和图外依赖，在 [Lean 探针](../Tests/SbomProbe.lean)中调用实际的 CycloneDX 和 SPDX 生成器，再把生成文档交回原测。原始断言和快照都要通过。现场文档还须通过 AJV 校验，动态时间与 UUID 另行检查。

| 格式 | 原版与回放各自的子测数 | 快照数 | 现场文档对数 |
| --- | ---: | ---: | ---: |
| CycloneDX | 28 | 25 | 27 |
| SPDX | 18 | 16 | 17 |

这些用例直接提供已选中的节点。安装树加载、工作区筛选与命令输出另见 [SBOM 命令差分](../scripts/check_sbom.py)。
