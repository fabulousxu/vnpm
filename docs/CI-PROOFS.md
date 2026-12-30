# npm ci 的清理授权与写入限制

本页对应 [P11 的 B5、B7](P11-PLAN.md)。[CiDelivery.lean](../Vnpm/Proofs/CiDelivery.lean) 连接库存、声明式扩展、扩展文件与清理决策，并核对实际 IO 函数返回的计划。[CiLinked.lean](../Vnpm/Proofs/CiLinked.lean) 进一步跟踪 `linked` 策略的预演、事务、元数据和失败分支。两者沿用 [Ci.lean 的单项判据](../Vnpm/Proofs/Ci.lean)和 [InstallSave.lean 的写入策略](../Vnpm/Proofs/InstallSave.lean)。兼容基线为 npm 12.2.3，提交 `7acc37758c66bd6c7fb04d80e21b61c2e886a71a`。

## 通过校验的充要条件

`Vnpm.Install.Ci.validate_iff` 对任意锁状态、虚拟树、目标树、补丁计划、扩展摘要与文件读取结果成立。[实际校验器](../Vnpm/Install/Ci.lean)返回空错误列表，当且仅当下列条件同时成立。

1. 目标树枚举的每个安装位置都在虚拟树中出现，最后一条同位置记录的版本相等，补丁的完整性字段和路径分别匹配。空串按缺省处理。`inventory_lookup` 从真实哈希表构造证明最后一条记录生效，无需假设位置唯一。单独多出的虚拟树位置不会导致库存比较失败，但仍会参与后续扩展校验。
2. 同位置、同版本的记录中，只要任一下载地址按锁的配置识别为 Git 来源，两者的下载地址就必须一致。`SameGitSource` 比较完整地址，包括保留的子目录。
3. [注册表包名检查](../Vnpm/Graph/RegistryAlias.lean)要求项目和工作区的普通、开发及可选依赖在锁中指向声明的包。`host: "npm:plain@1"` 使用 `host` 作为安装目录，要求包名为 `plain`。只检查已解析且包名非空、地址为空或使用 HTTP(S) 的目标。跳过链接、根、工作区目标、工作区边和 peer 约束。后者仍按原规则检查提供者版本。[证明](../Vnpm/Proofs/RegistryAlias.lean)将没有冲突等价为逐边满足 `Consistent`，并验证启用检查后成功绑定的普通项目边满足该条件。
4. 锁中的 `packageExtensions` 摘要与目标摘要精确对应，允许两者均缺失。目标根声明可编译为规则表。每个非根、非工作区的锁节点至多命中一个选择器。别名优先使用底层包名。若记录了来源，表中必须有记录的键，并至少有一个匹配包名与版本的规则。这是上游的两个独立检查，无法推出匹配的规则一定就是记录的键。
5. `.npm-extension` 文件指纹读取不能报错。有文件时锁必须有相符的摘要。没有文件时锁必须没有摘要，虚拟树枚举到的锁记录也不得含有按 npm 规则视为真的 `npmExtensionApplied`。

[虚拟树输入](../Vnpm/Runtime/Reify.lean)来自 `loadCiLock`。需要从旧版 `dependencies` 逐层展开记录时，[转换](../Vnpm/Lockfile/Legacy.lean)为安装和 `ci` 保留明确的注册表包名和精确版本。归档文件名不能改写这些字段。[证明](../Vnpm/Proofs/Inflate.lean)覆盖精确版本的来源、下载地址和摘要等其他字段不变、已有 `packages` 表不再转换，以及补充元数据与锁的摘要冲突时保留原节点。清理定理从这个调用返回的虚拟树出发，实际文件读取、响应和归档内容仍须独立检验。

补丁和扩展文件的 JSON 字段用 `MatchesField` 表达。期望值不存在时，归一化后的字段必须缺失。期望字符串存在时，字段必须存在，且实现中的 JSON 比较器返回真。Lean 4.37.1 将递归 JSON 比较器生成为不透明定义，因此未将其结果提升为任意 JSON 值的结构相等。

`cleanup_ok_iff` 与 `cleanup_error_iff` 覆盖 [清理决策](../Vnpm/Install/Ci.lean)的两种返回。合法的正常计划精确返回项目根及所有工作区路径，保留列表顺序。合法的预演返回空列表。任何一项失败，即使在预演中也只返回由完整错误列表生成的诊断，无法取得清理列表。该结论未规定错误列表内部不同项的相对顺序。

[CiOrder.lean](../Vnpm/Proofs/CiOrder.lean) 单独检查新链接与物理目标的诊断顺序。`ci_placement_order` 覆盖 `reconnect` 成功时的顺序，允许删行但不能颠倒保留下来的记录。`ci_new_link` 将该性质推到没有旧子节点时 `insert` 插入链接的成功返回。替换已有节点时，结论仍止于 `reconnect`。多个错误的命令行顺序和拒绝后残留文件由[组合差分](../scripts/check_ci_sequences.py)检查。

## 从 `reify` 的实际返回值追踪约束

证明直接展开 [Reify.resolve 与 schedule](../Vnpm/Runtime/Reify.lean) 和 [RootScripts.afterCleanup](../Vnpm/Runtime/RootScripts.lean)。Lean 标准库的 `MonadAttach.CanReturn` 对 IO 表示存在输入和输出状态，使动作正常返回指定值。证明从返回值反推各步可能返回的值，保留控制流中提前返回的错误分支，不指定系统调用的结果。`IOResult.bind_return`、`pure_return` 和 `catch_return` 由 Lean 的 IO 定义导出。这些推理是单向的，各个子动作的 `CanReturn` 不能反过来保证存在一次串联成功的运行。

| 定理 | 约束 |
| --- | --- |
| `resolve_ci_authorized` | 任意 `ctx.cmd = "ci"` 的成功准备结果均保持命令和预演标记，可找到相应虚拟树、成功的指纹读取结果以及上文全部校验条件，且清理目标精确对应返回的目标树。 |
| `after_cleanup_shape`、`after_cleanup_preserves` | 成功通过根脚本阶段后，上下文和求解结果保持不变。清理列表只能原样传递或清空，快照的有无保持不变，但内容可以刷新。 |
| `schedule_origin` | 调度结果保留完整准备记录。非 `package-lock-only` 且仍有清理目标时，差分使用的实际树来自 `bootstrap` 对清理后树的模拟。 |
| `ci_schedule_policy` | 将上述三条串接。调度所得清理列表为空，或在非预演时等于目标根及工作区。对于该计划下任意 [Publication](../Vnpm/Runtime/SaveInstall.lean)，若存在元数据写入，则一定非预演且路径仅可能为 `node_modules/.package-lock.json` 或 `yarn.lock`。因此不授权改写项目与工作区清单或根 npm 锁文件。 |
| `reify_steps`、`reify_preparation` | [执行入口](../Vnpm/Runtime/ExecuteInstall.lean)的成功返回要求 `resolve`、`afterCleanup` 两步都成功，且有快照当且仅当未预演。非全局 `linked` 安装还要求信号处理包装内的 `Linked.execute` 返回同一个结果，其他路径要求 `schedule` 成功。这项适用于任意调用该入口的命令。 |
| `reify_ci_gate` | 只给定命令为 `ci` 和 `reify` 成功返回，推出指纹与虚拟树读取、全部同步条件、初始目标和根脚本阶段后的目标限制。所有安装策略都适用。对于非 `linked` 策略，还能得到调度结果及上述元数据写入限制。 |

## `linked` 的事务和失败分支

`Vnpm.Runtime.Linked.reify_ci_linked` 只要求命令为 `ci`、非全局、策略为 `linked`，且 `reify` 正常返回 `.ok out`。结论将同一份已校验的求解结果、清理列表与[链接安装器](../Vnpm/Runtime/Linked.lean)的返回值关联起来。根脚本可能已消费清理请求，之后的审计和暂存必须保持命令、预演标记、求解结果和剩余清理列表。

- 预演时没有快照。清理列表为空，`finish` 在逻辑树上得到同一个 `out`，当前策略下的任何元数据写入列表都为空。
- 非预演时需要 `install` 成功。`install_commit` 给出 `Committed` 证据，包含快照检查、针对剩余列表的 `clean`、[元数据规划](../Vnpm/Runtime/SaveInstall.lean)、成功报告、`saveWrites`、将同一列表传给 `Session.write` 以及暂存目录清理的正常返回。
- `ci_publication` 证明，给定链接缓存时，返回的树精确等于 `publicationTree`。当且仅当隐藏锁策略开启且规划参数 `modules` 为真时，写入列表正好有一个 `node_modules/.package-lock.json`，内容来自该缓存的序列化。其他情况下列表为空。不包含 `yarn.lock`、根锁或任何清单。
- `HiddenWrites` 和 `hidden_checked` 将规划与[事务写入检查](../Vnpm/Runtime/Transaction.lean)连接起来。若仍有清理请求，隐藏锁的预期旧值为缺失。否则取当前快照的记录。只要有写入项，成功的写入阶段要求 `read?` 能返回该预期值，即使新旧内容相同也执行检查。

`install_error` 独立检查 `Linked.install` 正常返回 `.error err` 的分支。要么变更任务或保留链接任务构造失败，要么存在同根事务，其回滚和恢复通知都正常返回。`Transaction.with_session_return` 对任意回调保留原返回值，并要求结构化拒绝经过回滚和恢复通知，接受结果则要求清除事务暂存目录。

### 回滚失败通知

普通安装的 [`installTree`](../Vnpm/Runtime/InstallTree.lean) 和链接安装的 [`install`](../Vnpm/Runtime/Linked.lean) 都将 `Observer.failed`、`Reify.rejected` 与恢复通知传给 [`withSessionObserved`](../Vnpm/Runtime/Transaction.lean)。仅锁文件模式与脚本前清理仍走 `withSession`，其失败观察器为空操作。`with_session_observed_return` 和 `with_session_return` 分别证明两种接口正常返回时的同一约束。

- `with_session_observed_diagnosis` 逐个输入状态比较两种接口。要么返回值及状态完全相同，要么结构化拒绝后的回滚出现异常。后者两端均抛出包含回滚错误和备份目录的同一诊断，观察器可以改变最终状态。
- `with_session_rollback_failure` 单独展开后一条执行路径。给定根检查、临时目录分配和权限设置、回调正常返回被拒绝的值及回滚失败这一连续状态序列，最终结果必为带有该诊断的 IO 异常，最终状态精确等于观察器接收被拒绝值和诊断文本后的状态。这个结论也适用于观察器未改变状态的情形。
- `reify_observer_notice` 将上面的状态比较落实到[安装观察器](../Vnpm/Runtime/Reify.lean)。通知参数保留原 `CLI.Result` 及恢复错误文本。使用这些参数决定是否继续恢复补丁元数据的逻辑由补丁命令负责。

这些结论限定在 Lean 控制流和返回值。抛出的 IO 异常、回滚自身失败、进程中断和脚本的任意副作用均没有恢复保证。证明没有假设文件系统状态跨步骤稳定，未覆盖每次底层文件操作、指纹算法、实际磁盘内容或并发替换。预演限制针对清理列表和元数据计划，不能据此断言预演中的所有脚本和外部调用都无副作用。

## 复核入口

运行 `lake build Vnpm.Proofs.CiLinked` 可同时构建两个模块，也可在依赖已构建后使用 `lake env lean` 分别检查源文件。`CiDelivery` 有 26 条定理，含 5 条私有辅助定理。`CiLinked` 有 27 条，含 5 条私有辅助定理。逐条核对 `#print axioms`，依赖仅为 `propext`、`Classical.choice`、`Quot.sound` 的子集。聚合检查遵循[证明清单](PROOFS.md)。

- 上游 `test/lib/utils/validate-lockfile.js` 的 `extra inventory items on virtualTree`、`mismatching patch integrity or path`、`packageExtensions: locked identity matching two selectors` 与 `npmExtension: provenance without a root hash and no file fails` 分别对应库存、补丁与两类扩展。参见 [Lean 探针](../Tests/Ci.lean)和[差分入口](../scripts/check_ci.py)。
- 上游 `test/lib/commands/ci.js` 的 `should throw error when ideal inventory mismatches virtual`、`preinstall runs before reify for npm ci`、`a failing preinstall prevents reify for npm ci` 与 `should remove dirty node_modules with hoisted workspace modules` 涉及真实副作用。[链接脚本差分](../scripts/check_linked_scripts.py) 的 `linked_root` 另含 `ci` 普通、预演和仅锁文件等分支。这里给出与命题的对应关系，原测执行和 vnpm 行为结果单独登记。

### 失败后的目录状态

[安装用例](../scripts/check_install_orphans.py)与 [ci 用例](../scripts/check_ci_orphans.py)对照同一初始项目，检查孤立锁项、工作区、脚本事件、命令结果、文件树和回环请求。每次 `ci` 及后续查询都单独检查输入锁文件的原始字节。安装组含 30 对命令。清理组的 30 对命令中，29 对要求一致，另 1 对保留明确的回滚差异。

差异对应 `test/lib/commands/ci.js` 的第 18 项。在没有根 `preinstall` 的项目中，严格脚本策略拒绝构建时，npm 已清理原来的 `node_modules/old.txt`。vnpm 将清理和安装放在同一事务中，拒绝后恢复旧文件。测试要求额外的文件与原文件内容、权限完全相同，其余文件、退出码、双流与请求必须一致。同一项目配置受控根钩子时，清理先于钩子提交，双方均删除旧文件。这里列出的差异未计入一致用例。

## 普通安装的实际写入和两种策略的清理

[CiWrites.lean](../Vnpm/Proofs/CiWrites.lean) 的 `reify_ci_writes` 适用于命令为 `ci`、非全局、策略不为 `linked` 且 `reify` 正常返回 `.ok out` 的情况。`reify_ordinary_route` 沿同一次调度继续到返回报告的分支，避免把多次 IO 得到的计划混用。

- 预演必须通过包内依赖检查和审计拦截检查，由 `finish` 返回结果，清理列表与元数据计划都为空。
- 仅锁文件模式下，`lock_only_commit` 仍要求快照检查、处理剩余清理目标和传递元数据给事务写入器。
- [完整安装](../Vnpm/Runtime/InstallTree.lean)还要求实际暂存、生成文件任务、在同一包事务中应用任务、构建和清理打包依赖。`install_tree_commit` 同时覆盖沿用初始元数据和可选构建失败或树刷新后重新生成元数据的分支。暂存时可通过 `dropRecords` 移除未应用的补丁记录，保留其余求解结果。
- `ci_publication_files` 证明成功的 `publication` 也返回 `publicationTree`。写入列表先是按隐藏锁策略和 `modules` 决定的零或一个隐藏锁，再是零或一个 `yarn.lock`。后者要求隐藏锁策略开启、已有 Yarn 输入且从可见树生成了文本。两项均不允许改写项目清单和根 npm 锁。`ci_files_checked` 要求写入器逐项读到预期旧值，包括第一项内容未变化时的第二项。
- `install_tree_error` 将返回的错误分为任务构造失败、事务前冲突、捕获的 IO 异常诊断，以及经过回滚和恢复通知的结构化拒绝。`lock_only_error` 区分元数据规划失败、报告拒绝和异常诊断。上述条件不保证 IO 异常发生后回滚成功。

两种安装策略对树采用相同规则。隐藏元数据关闭时，`publicationTree` 直接返回传入的树。开启时，返回 [`Install.Diff.materialized`](../Vnpm/Install/Diff.lean) 处理过的树。若链接目标正是节点自己的位置，该节点会清除 `link` 和 `linkVersion`，按普通包处理。此时不能要求整棵树与输入相等。若任意 `tree.node? loc` 取得的节点均无此类自指链接，[DiffChildren 的保持定理](../Vnpm/Proofs/DiffChildren.lean)、`ci_publication_unchanged` 和 `ci_publication_files_unchanged` 共同给出返回树等于原树的结论。普通安装的 Yarn 内容也使用实际返回树的可见投影。

`reify_ci_cleanup` 同时覆盖普通与 `linked` 策略。成功的非预演项目 `ci` 必须有一次针对完整非空清理列表的事务返回证据，列表为已校验的根目录及所有工作区。若根 `preinstall` 消费该请求，`preinstall_consumes` 还要求脚本前的事务、脚本执行和隐藏锁重新读取均成功，安装器收到空列表。否则安装器使用原清理列表和原快照。

`clean_checks` 对原列表中的每个目标成立，包括去重前的重复路径。父路径检查返回缺失时可以跳过。否则 `node_modules` 必须缺失或为目录。若是目录，读取的每个条目都要求对应的 `retire` 正常返回。该结论受前文 `CanReturn` 的限制，不能推出并发写入后目录仍为空。

运行 `lake build Vnpm.Proofs.CiWrites` 可连同前两个模块一起构建。新增 23 条定理含 5 条私有辅助定理，逐项 `#print axioms` 只依赖标准逻辑基础。行为复核见[安装差分](../scripts/check_reify.py)和[根脚本差分](../scripts/check_root_lifecycle.py)。

## 从命令入口到用户收到的错误

[CiCommand.lean](../Vnpm/Proofs/CiCommand.lean) 以 [InstallCommand.run](../Vnpm/Commands/Install.lean) 收到的 `doc.path = "ci"` 为入口。这里的返回值是完整的 `CLI.Result`，包括退出码、输出文本和内部错误标识。外层 CLI 的参数解析、信号处理和写入终端还在证明范围之外。

### 拒绝顺序和实际请求

`ci_validate`、`ci_allowed_iff` 与 `ci_rejected` 给出[真实校验](../Vnpm/Install/Command.lean)的首个拒绝条件和命令的 IO 动作等式。先检查全局模式，再依次检查命令行层的 `allow-unused-patches` 和 `ignore-patch-failures`，最后检查项目脚本策略冲突。两个开关只要在该层出现就会拒绝，包括显式设为假。拒绝路径只执行前置审计警告动作，随后返回原错误，退出码为 1。JSON 模式下标准输出为对应的 `jsonError`，其他模式为空。若警告动作本身抛出异常，不能推出命令正常返回。

`prepare_ci` 和 `ci_request_limits` 将成功的 [prepare](../Vnpm/Runtime/Reify.lean) 追溯到原始项目、工作区选择和 `Install.arguments`。请求不含新增、移除或更新目标，禁用保存，启用锁文件，扩展配置的 `ignore` 标志为真。后者不免除锁中的扩展和扩展文件指纹校验。`ci_ready_request` 证明外部脚本会话及脚本策略配置保留请求、显示配置和预演标记，且项目非全局。

### 返回与提交的关系

`run_ci_iff` 与 `execute_ci_iff` 双向刻画[命令执行](../Vnpm/Runtime/ExecuteInstall.lean)的正常返回。相邻步骤共用明确的输入和输出状态，依次经过警告、拒绝检查、准备、脚本策略配置和安装。首个失败保留原始结果和状态。`checkSelf` 和 `beforeResolve` 在此命令下均为纯成功返回，根 `preinstall` 仍由安装内部的 `afterCleanup` 处理。

给定同一前缀和安装返回值，`ci_delivery_iff` 区分两条路径。

- 安装返回 `.error err` 时，整条命令原样返回 `err`，终态就是安装终态。此前可能已经完成根脚本所需的清理，不能据此推断目录从未变动。
- 安装返回 `.ok out` 时，先输出 `out.messages`，再处理依赖变更钩子和根脚本，最后调用已清空消息字段的报告函数。任何一步返回错误都保留该步的结果和终态。脚本可自行改变文件。

`ci_post_nonzero` 处理第二条路径中命令最终退出码非零的情况。`ci_installation` 将同一调度的锁校验、剩余清理目标与实际安装分支关联。预演时无清理目标和元数据写入。非预演时可得到对应的 `CiCommit` 或 `Linked.Committed`，包括事务写入和暂存目录清理的返回证据。即使命令最终失败，也已经通过安装提交分支。此处安装内部仍使用前文单向的 `CanReturn`，未证明磁盘持久性或后续脚本不改写文件。

| 失败阶段 | 必要条件 |
| --- | --- |
| 依赖变更钩子 | 未忽略脚本、未预演且计划有实际变化。 |
| 根脚本阶段 | 变更钩子正常通过，未忽略脚本。仅锁文件和预演均不自动禁用根脚本。此阶段也可能在读取项目清单时失败。 |
| 最终报告 | 两个钩子阶段均已通过。必须有树自身的全局标记触发的内置包保留错误、已有审计错误，或非静默且非 JSON 的摘要渲染错误之一。 |

因此启用 `ignore-scripts` 后，安装成功但命令非零只能来自报告阶段。`report_ci_nonzero` 保留树自身全局标记的条件，未假设该标记等于调用者的配置。`ci_detail_error` 证明[安装审计摘要](../Vnpm/Install/QuickAudit.lean)的错误充要条件为存在非空报告、所有发现均为 `info` 且消息与[渲染器](../Vnpm/CLI/AuditReport.lean)给出的错误一致。此时命令保留基础安装摘要，退出码为 1。其他步骤传递的任意 `Result` 不会仅因被包装为 `.error` 就被当作非零。

本模块含 26 条定理，其中 6 条为私有辅助定理。运行 `lake build Vnpm.Proofs.CiCommand` 可连同前置模块构建。逐条 `#print axioms` 的依赖均在前文列出的标准逻辑基础内。相应行为用例见[根脚本差分](../scripts/check_root_lifecycle.py)、[审计报告测试](../Tests/AuditReport.lean)和[报告差分](../scripts/check_audit_report.py)。
