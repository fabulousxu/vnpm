# 同级目录的可执行入口与事务

[P11 A1](P11-PLAN.md) 回补 P7/P8 的安装与重建逻辑。基线是 npm 12.2.3 的 `7acc37758c66bd6c7fb04d80e21b61c2e886a71a`。Linux 专项共 109 组，其中 **85 组一致，24 组保留差异**。原计划的 37 组兼容用例与 16 组保护用例均在其中。

## 从声明到落盘

以项目 `/app` 的 `node_modules/a` 指向同级目录 `/app-tools` 为例。包声明 `go` 对应 `bin/go`。项目内入口为 `node_modules/.bin/go`，链接文本是 `../a/bin/go`，读取时则以 `/app-tools` 为根访问 `bin/go`。这样移动安装槽位仍会影响链接的解析，物理来源也能单独检查。

1. [安装](../Vnpm/Runtime/InstallTree.lean)可一次提交整批入口，也可由[构建队列](../Vnpm/Runtime/BuildScripts.lean)分别处理普通依赖与链接。两次调用共享同一操作的 `Scope.claimed`。[batchPlan](../Vnpm/Install/BinLinks.lean) 按普通依赖在前、链接在后的顺序为每个目标取首项。预留发生在检查脚本之前，首项缺失也会占位，另一包的其他命令仍能发布。
2. [binSource](../Vnpm/Install/Link.lean) 对项目外的入口检查链接槽位和物理来源，只有脚本路径重新相对于来源目录计算。[普通本地安装](../Vnpm/Runtime/GlobalLayout.lean)不给外部根写入授权。[显式链接与一次性安装](../Vnpm/Runtime/LinkBins.lean)使用指定的根列表和独立会话，缺失授权会话会报错。
3. [createFrom](../Vnpm/Runtime/BinLinks.lean) 检查相对路径、项目元数据、父目录和末项类型。脚本不存在时跳过，目录入口仅建链接，已有同文本链接可直接返回。其余常规文件先发布链接，再调用 `Source.fix`。需要修改模式或首行换行时，只读来源会拒绝，受管来源通过暂存文件替换。
4. [Transaction.withSession](../Vnpm/Runtime/Transaction.lean) 遇到异常或调用方判定失败时按日志回滚。[Lean 回归](../Tests/SiblingBins.lean)在后一个入口移走前读取已发布的首个链接，再触发只读拒绝，检查旧链接、旧文件、脚本内容和权限均已恢复，先前由缺失脚本预留的目标保持空缺。

全局安装另由 [GlobalLayout](../Vnpm/Runtime/GlobalLayout.lean) 检查全局槽位和允许的来源，使用包目录、前缀和授权来源各自的会话。它共享同一套批次占位逻辑，并在发布前检查普通包与链接的重名冲突。`--install-strategy=linked` 则经 [LinkedScripts](../Vnpm/Runtime/LinkedScripts.lean) 调用 [LinkedFiles.buildBins](../Vnpm/Runtime/LinkedFiles.lean)，其占位集合是单次调用的局部变量。该路径复用只读脚本检查，下面的跨批次结论仅适用于传递了前一批占位集合的路径。

## 内核核验的范围

[BinAuthorization.lean](../Vnpm/Proofs/BinAuthorization.lean) 调用已有的 [BinLinks](../Vnpm/Proofs/BinLinks.lean) 与 [Link](../Vnpm/Proofs/Link.lean) 定理。8 个公开定理与 4 个辅助定理的传递公理均限于 `propext`、`Classical.choice`、`Quot.sound` 的子集。

| 定理 | 对实际函数的约束 |
| --- | --- |
| `winner_iff`、`winner_origin` | 选中当且仅当目标未被先前批次占位，且查得的首个同目标候选等于该完整记录。每个 `batchPlan` 结果都有原输入和 `ordered` 中的节点、`binRoot` 和 `Package.bins` 声明可追溯，并给出三条具体路径的计算式。 |
| `external_winner` | 选中记录经 `binSource` 接受并返回外部模式时，节点是满足 `Materialize.writable` 的链接，其物理目录等于记录的所有者。重定基脚本通过 `safe`，入口与链接文本仍根据原槽位计算。外部模式是 `explicitRoot` 当且仅当所有者在授权列表中。 |
| `build_authorized_sources`、`ordinary_build` | 两份会话表在授权根上的查询均相同，则 `Executables.build` 的整个 IO 动作相等。授权列表为空时传入任意会话表都等价于默认调用。 |
| `readOnly_fix_iff`、`readOnly_fix_observations` | 给定起止 IO 状态，只读 `Source.fix` 成功当且仅当按顺序读取元数据、权限与字节均成功，大小不超限，首项权限存在，且 `mode` 和 `repair` 都无需改变观测值。每个可成功返回的调用都能给出这样的观测，权限值小于 512。 |
| `readOnly_fix_refusal` | 上述读取成功、大小合规、权限首项存在时，只要权限或字节需要改变，就在读完字节的状态上返回含实际路径的 `Refusing to modify external executable` 错误。 |

`writable` 只判定安装槽位是否合法。文件系统是否可写、实际指向何处仍由运行时检查。IO 证明展开了 Lean 的操作顺序，状态参数本身不描述磁盘内容。它依赖 Linux 文件系统、Lean IO、`/proc/self/status` 中的 umask、`/usr/bin/stat`、`ln` 和 `readlink` 的行为。已有同文本链接等提前返回路径不会调用 `fix`，命令成功也就不能推出所有外部文件均可执行。回滚依赖同文件系统内的重命名、独占目录和恢复操作成功。恢复失败时会报告保留的备份，提交后清理失败也会单独报错。没有证明跨目录原子提交、崩溃恢复或并发目录替换下的隔离。

## 专项差分与 24 组差异

[check_sibling_bins.py](../scripts/check_sibling_bins.py) 关联 Arborist 的 `test/arborist/reify.js` 和 `rebuild.js`，在文件开头列出 7 个上游测试名。[差分入口](../scripts/differential.py)从[固定 Git 对象](../scripts/reference.py)导出独立 npm 副本。两边在相同路径重建相同初始条件，使用临时 HOME、缓存与全局前缀。只运行受控离线样例。85 组一致用例分为本地 73 组、全局 12 组，逐项比较退出状态、双流、目录、链接文本、文件字节与低九位权限。涉及本地归档缓存时，[比较器](../scripts/check_fetch.py)保留原始索引，核对摘要和时间范围，再归一化时间及相应校验字段。

| 数量 | 场景 | 单独断言的结果 |
| ---: | --- | --- |
| 10 | `install`、`ci`、`install ../tool`、`rebuild`、`install --install-strategy=linked` 各测缺执行位和首行 CRLF | npm 成功并修正外部脚本。vnpm 返回 `EINSTALL` 和只读拒绝原因，恢复初始快照。 |
| 6 | `install`、`rebuild`、linked 安装各测末项链接和父目录链接 | npm 经链接修改实际文件。vnpm 分别报告文件或父目录不安全，恢复初始快照。 |
| 3 | `install`、`ci`、`rebuild` 预置旧入口链接与普通文件，随后遇到需修正的外部脚本 | npm 替换入口并修正脚本。vnpm 拒绝并恢复两种旧入口与外部内容。 |
| 1 | `ci` 清理已有同文本链接后重新建链 | npm 修正外部脚本。vnpm 拒绝并恢复原链接及原脚本。 |
| 4 | 全局 `install ./z.tgz .`、`rebuild` 分别开关 `--ignore-scripts`，普通包有脚本且未加 `--force` | 两边退出 1 且双流相同，均报告 `EEXIST`。npm 留下 `bin/run`，安装还留下项目链接，重建还改变普通包脚本权限。vnpm 预检拒绝并保留项目与前缀原状。安装缓存仍须匹配，额外检查归档原始字节。 |

这 24 组是继续跟踪的行为差异。差分断言同时核对 npm 的副作用与 vnpm 的保护结果，不能计入兼容通过数。
