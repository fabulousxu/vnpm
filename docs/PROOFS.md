
# 证明与执行路径复核

从 vnpm 根目录运行 `python3 scripts/check_proofs.py`。报告位于 `.lake/build/proofs/report.json`，声明明细位于同目录的 `kernel.jsonl`。默认差分会重新生成，忽略目录中的旧报告不作为通过证据。检查过程不执行 npm，也不读取项目的用户配置。

## 如何读报告

1. [聚合模块](../Vnpm.lean)必须导入全部库源码。[Lean 检查](../Tests/Main.lean)按声明归属模块检查 `Vnpm`，同时保留原来按命名空间和按名检查的范围。每条声明均用 `Lean.collectAxioms` 检查传递依赖。项目内公理一律拒绝，允许的标准逻辑基础只有 `propext`、`Quot.sound`、`Classical.choice`。
2. [声明提取器](../scripts/proof_inventory.lean)读取 Lean 环境的类型、定义体、选择位置和原始私有名称。驱动程序将 Main、Vnpx、Prefix、Arborist、Api 和[手册构建入口](MANUAL.md) Manual 的实际定义放在各自命名空间重新展开并检查，统一使用已构建的库，避免 main 重名。清点时不执行这些入口。Manual 仅用于构建，核对运行时可达性时应单列。核对每条手写 theorem 对应的模块、名字和行号，避免将自动生成的等式、结构体的证明字段或派生实例计为手写定理。
3. [索引器](../scripts/check_proofs.py)沿定义体引用从各入口遍历，按源码中 def、abbrev 的声明位置统计，排除 Proofs 目录中的辅助定义。每条定理记录完整命题引用 `statement`、其中来自入口可达函数的 `direct`、相应入口 `drivers` 和在入口之外的函数 `other`。未直接被命题提及的入口可达函数列入 `unreferenced`。入口外函数列入 `outside`。外部接口列入 `extern`。
4. 静态遍历可能计入被擦除的参数、未走到的分支及前提中出现的函数，也可能看不到经其他函数封装的语义。一个命题可同时提及共享谓词和仅供库使用的算法。应结合命题的量词、前提、所用函数和运行时检查逐条判断。不能把计数除以函数总数作为正确性覆盖率。

## P11.11a 基线

2026-12-21，Lean 4.37.1，含 P11.10c。667 个模块、26,193 个声明。7,153 个 theorem 声明中有 1,356 条手写定理，14 条为私有声明。具有源码位置的另外 16 项来自自动派生和结构体投影等。未发现项目公理或未允许的公理依赖。

| 手写定理的传递依赖 | 数量 |
| --- | ---: |
| 无 | 13 |
| propext | 71 |
| propext、Quot.sound | 29 |
| propext、Classical.choice | 12 |
| propext、Quot.sound、Classical.choice | 1,231 |

4,019 个可定位的业务函数中，3,988 个从三个入口之一可达。1,339 条手写定理直接提及其中的 1,355 个不同函数。其余 2,633 个可达函数没有被手写定理的命题直接提及。其余 17 条定理分为以下几组。

| 组别 | 声明和适用范围 |
| --- | --- |
| 辅助引理 | `Graph.Flags.bit_le`、`SemVer.succ_lt`、`SemVer.pair_compare`、`Audit.Repair.map_source`、`Decimal.beyond_width` 支持布尔、排序、异常和数值推理。 |
| 值与字段 | `Lifecycle.Browse.target_part`、`Patch.safe_target`、`Patch.no_drift`、`Archive.entry_no_parent`、`Archive.component_safe`、`Install.Isolated.no_self_link`、`Install.Isolated.task_component`、`Install.Extract.safe_member` 和 `Decimal.lt_exact` 约束携带证据的结构或比较实例。 |
| 版本选择库 | `SemVer.Range.pick_mem`、`pick_dominates`、`scan_mem` 支持 `Range.select` 的扫描。实际 [SemVer 探针](../Tests/SemVerProbe.lean)使用它比较最小和最大满足版本。注册表选版走[不同的排序规则](../Vnpm/Registry/Pick.lean)，不能套用这一结论。 |

当时入口外还包括[锁文件探针的写入封装](../Vnpm/Runtime/SaveLock.lean)，P11.12b 的实际树和虚拟树保存路径现也调用该接口。同样需要跟踪部分重合的性质。[缓存](../Vnpm/Proofs/Cache.lean)的单文件 fold 和全目录累计、[安装事务](../Vnpm/Proofs/Transaction.lean)的可逆操作与实际日志、[替换](../Vnpm/Proofs/Replacement.lean)的前置条件与目录观察都需区分。后续按组提高对运行时路径的约束。

## 信任边界

- P11.11a 的 13 个 Lean 外部入口属于 [Posix](../Vnpm/Runtime/Posix.lean)、[Terminal](../Vnpm/Runtime/Terminal.lean)、[CacheLock](../Vnpm/Runtime/CacheLock.lean)、[Payload](../Vnpm/Runtime/Payload.lean)、[Digest](../Vnpm/Runtime/Digest.lean) 和 [Archive](../Vnpm/Runtime/Archive.lean)。索引器只在 Runtime 接受有源码位置的外部接口。其实现、ABI、系统调用、动态库、进程与外部工具行为需要测试和环境保证。
- 复核初始化模板时共 23 个外部入口，另涉及 [ApiChannel](../Vnpm/Runtime/ApiChannel.lean)、[Http](../Vnpm/Runtime/Http.lean)、[Launcher](../Vnpm/Runtime/Launcher.lean) 和 [InitChannel](../Vnpm/Runtime/InitChannel.lean)。初始化模板新增启动、读、写、回收四项。[进程](../native/process.c)用 Unix 套接字对和 `posix_spawn` 传递描述符 3，[通道](../native/api-channel.c)收发原始字节。标准流留给用户脚本。[消息证明](../Vnpm/Proofs/CustomInit.lean)检查长度编码、截断、给定解析结果的传递、环境筛选和退出码。操作系统实际交付的字节、子进程状态、用户程序行为及其终止性不在结论内。
- P11.11a 的内核环境中另有 117 个标为 unsafe 的构造器索引实现、102 个标为 partial 的递归实现。均为 Lean 生成的、无源码声明位置的 `ctorIdx._impl` 和 `_unsafe_rec`。遇到其他形式会报错。它们与手写的终止性证明、内核检查得到的结论和最终机器码运行的可信度分别审视。
- [上游对照](UPSTREAM.md)、[命令表](COMMANDS.md)和[性能测量](PERFORMANCE.md)是独立的运行证据。没有证明文件系统不会在检查后变化、外部工具必定按约定运行、所有网络与平台行为一致，或全部命令在所有输入上等价。

## P11.11b 缓存与安装日志

- [缓存目录读取](../Vnpm/Runtime/Cache.lean)逐文件使用 `Cache.index rows prior`。新增[四条定理](../Vnpm/Proofs/Cache.lean)，证明分段回放与拼接相同，并且当其他文件无相同键时，完整扫描结果与单个桶的直接查询相同。删除记录同样参与回放。假设读取期间没有外部写入，不假设未经验证的磁盘行一定有效。[测试](../Tests/Cache.lean)含五种桶内容及实际文件六次追加后的扫描，原有 137 步互操作与链接拒绝保留。
- [安装执行](../Vnpm/Runtime/Transaction.lean)按动作顺序采集端点，检查读到的名称与清单完全一致，通过 `permit` 后才执行。只有系统操作返回成功才调用 `record`，失败回滚时使用 `recover`。新增[四条定理](../Vnpm/Proofs/Transaction.lean)证明缺项和错序无法获准，在同一存储快照下端点判定与全状态转换一致，最新动作的逆操作排在最前，以及已完成的每一步如何保持日志可逆。
- 证明涉及的 `run` 是按 `step` 顺序组合的状态转换。实际操作能否恢复取决于观察和修改期间没有其他写入、目录的额外约束、系统调用确实产生预期效果、日志操作和逆操作都能完成。[八个时点](../Tests/Transaction.lean)逐一比对尝试记录、成功前缀、回滚顺序、恢复的项目和外部链接目标，另测六种不合规的观察记录。保留原有回滚冲突备份与中断测试。

## P11.11c 注册表选版

- [实际回退路径](../Vnpm/Registry/Pick.lean)优先取受允许的默认标签。没有首选项时先排除不满足范围的版本，再按回避、策略限制、暂存、弃用、引擎和版本次序选取。[新增十条选版定理](../Vnpm/Proofs/Pick.lean)涉及首选分支、回退候选来源、存在未回避候选时的优先级、空集判断、稳定的同分处理以及版本上界。原有最高得分与禁止策略检查保持原命题。
- 对数字预发布标识具有规范写法且低于 SemVer 安全整数上界的候选，线性扫描保证最高分中版本最大。超出条件时，比较可能不满足传递性。例如 `1.0.0-9007199254740992.1`、`1.0.0-9007199254740993.2`、`1.0.0-9007199254740992.3` 在 `>=1.0.0-0` 下相邻两项都比较相等，第一项却低于第三项。上游选第一项，原先逐项扫描选第三项。
- 特殊路径按本机 Node 的比较顺序执行[有序段识别和插入](../Vnpm/Data/RunSort.lean)及[双向归并](../Vnpm/Data/RunMerge.lean)，从结果取首个最高分。十二条[局部](../Vnpm/Proofs/RunMerge.lean)和[整体](../Vnpm/Proofs/RunSort.lean)定理在不要求比较具有传递性的条件下证明排列不变。仍未证明与所有 Node 版本的排序实现等价。
- 首轮只纠正短列表时，另测 128 份目录有 58 个不同的结果，均为至少 64 个候选。追踪到反向归并的先后次序和最后一次批量取值对下一个阈值的影响。修正后[默认数据对照](../scripts/check_pick.py)含 5,622 组选版、724 组完整排列，含数量上限为 2,048 的随机与结构化样本。另有 Lean 的重复键稳定性测试。

## P11.11e 文件写入

- [共享写入入口](../Vnpm/Runtime/Write.lean)拒绝含 NUL 的路径、目录、悬空链接和与先前内容不符的目标，区分不存在与空文件。替换配置或缓存时，在同目录独占创建暂存文件，刷新后再次读取原文件并检查解析后的绝对路径。已存在的清单保留原位写入，删除配置时仅删除指定的链接。
- [四条定理](../Vnpm/Proofs/WriteGuard.lean)说明选择目标的充要条件、内容改变和目标改变时的拒绝分支，以及提交所用路径与两次观察的一致性。依赖文件系统如实返回观察值。相同路径和相同内容不能证明是同一 inode，不能排除最后一次检查与操作间有其他写入，也不保证进程中断时原位更新的完整性。
- [临时目录测试](../Tests/WriteGuard.lean)在真实准备与提交之间更换文件链接、父目录链接、改写内容、删除文件或创建空文件，验证拒绝后原数据未被覆盖。另测稳定链接上的写入和删除。重新对照配置写入、认证、编辑器、清单修改和修复 294 例。
- 本次[清点](../scripts/check_proofs.py)覆盖 672 个模块、26,633 个内核声明、1,397 条源码定理，其中 1,380 条直接提及从入口静态可达的定义。后续增量以每次运行生成的报告为准。

## P11.12b 诊断入口

加入第四个入口时共有 698 个库模块、27,777 个内核声明与 1,457 条手写定理，其中 1,440 条直接提及入口可达函数。四个入口共触及 4,170 个有源码位置的业务函数，1,433 个出现在这些命题中。[Arborist 的证明](../Vnpm/Proofs/Arborist.lean)将保存目标和重建后的文件名联系起来。隐藏目标沿用锁文件投影的定理，得到版本 3，且没有根记录和旧版 dependencies。时间和 PID 由操作系统提供，比较器另查真实观察值。格式化的重访定理约束已访问位置不再展开，未声称命令输出与任意版本的 JS 控制台字节等价。

## P11.11e 带属性的手写声明

识别同一行上的 `@[simp] theorem` 和 `@[inline] private def` 等带属性的声明。对带选择位置的所有内核 theorem 反向检查。由 Lean 的 `Environment.isProjectionFn` 确认的结构体字段和指向 `deriving` 行的派生实例单列在 `generated_theorems`，其余位置必须找到具名 theorem，否则检查报错。没有选择位置的编译产物仍检查公理依赖。

清单只支持当前项目使用的源码布局，非平凡的嵌套属性或跨行名称可能需要扩展识别规则。检查未涵盖的带位置定理会报错。入口可达性的统计增加了此前漏记的 [二维码掩码判断](../Vnpm/Data/QrMatrix.lean)中的私有 `Vnpm.Qr.pattern` 函数。

## P11.13b 前缀启动选择

[前缀程序](../Prefix.lean)使用 [program 与 target](../Vnpm/CLI/Launcher.lean)。[9 条新增定理](../Vnpm/Proofs/Launcher.lean)中，program_npx_iff、program_npm_iff 核对命令拼写，ready_iff、installed_iff 约束文件观察与候选成员，target_selected 要求离开自带程序时存在合格的受信候选。target_direct、target_unix、target_unavailable 与 project_target 分别约束两种布局的先后顺序、无可选目录及项目配置限制。它们使用外部观察值为输入，不证明磁盘上的文件在启动时仍保持该状态。

此次清点有 1,240 个模块、49,880 个内核声明和 4,122 条源码定理，4,089 条直接引用入口静态可达的函数。6,711 个入口可达函数中有 3,051 个出现在命题里。新增 9 条均包含前缀程序的可达函数，分别检查传递公理，仅依赖 propext、Quot.sound、Classical.choice 的子集。计数不能代替对命题充分性的评审。

### P11.13d.1 依赖顺序

[assemble_eq_foldl](../Vnpm/Proofs/Dependency.lean) 证明 [collect](../Vnpm/Graph/Dependency.lean) 验证完所有组后调用的 assemble 与从空列表逐条 attach 完全相等。fixed_move 和 eligibleRev_spec 给出前缀中已由工作区占据的键集合，latest_spec 允许任意已见集合和尾部列表。结果等式包括位置和依赖记录的每个字段，assemble_unique 由此继承。4 条新定理及既有唯一性定理的传递依赖均为 propext、Classical.choice、Quot.sound。该等式没有对哈希代价、字符串长度或内存给出界。

### P11.13d.2 预计算排序键

[orderNodes_eq_mergeSort](../Vnpm/Resolver/Requirements.lean) 使用 List.map_mergeSort 对任意树、任意节点列表证明和原比较函数排序后逐项相同，包括重复键。[ordered_eq_partitions](../Vnpm/Proofs/BinLinks.lean) 进一步证明 bin 竞争中普通包分区在前、链接分区在后且两段顺序与原函数一致。[next_live](../Vnpm/Proofs/ApiArbIdealBuild.lean) 保留原命题并沿用排序等式。三者的传递依赖均为 propext、Classical.choice、Quot.sound。未将本地路径比较推广到所有 ICU 环境。

### P11.13d.3 目录缓存

[placeCached_eq](../Vnpm/Proofs/Tree.lean) 对任意初始缓存和增量表证明 [Index.build](../Vnpm/Graph/Tree.lean) 每次取到的节点与未缓存定位相同。缓存值的依赖类型要求它等于当前根目录、实际节点路径的纯词法运算。没有把最近父包、链接判断或工作区归属存入缓存。placeCached_declares 覆盖后续声明的完整 Except 值，placeCached_records 证明非根节点的键被保存。三者均仅依赖 propext、Classical.choice、Quot.sound。

### P11.13d.4 校验记录与重连

[七个新命题](../Vnpm/Proofs/Tree.lean)从 Validation.recall_eq 开始。checkCached_eq 量化全部来源、声明与候选，checkCached_locked 确认有锁元数据时重算且不留下可复用项。cached_bind、row_eq 将单次校验等式推广至边记录和任意长度的完整出边列表。reconnect_outgoing 对每个位置的查询相等，包括位置缺失。reconnect_incoming 对整个反向表给出等式。旧数组可以来自其他图、不同声明次序或不同长度。先验条件由 [Saved](../Vnpm/Graph/Validity.lean) 的值和证明共同给出，构造新条目时直接调用当前校验函数。7 条定理和原绑定、存在性证明的传递依赖均限于 propext、Classical.choice、Quot.sound。

### P11.13d.5 候选启动

[seed_select 与 propose_eq_unshared](../Vnpm/Proofs/Ideal.lean)量化任意来源、上次候选组和请求，后者还量化提供者、任意 Monad 和深度上限。定理直接使用运行代码的 seed 构造函数，比较共享初始树与每条请求按需调用 start 的完整 ExceptT，包括早返、选择、递归求解和错误。两条均仅依赖 propext、Classical.choice、Quot.sound。运行时 Thunk 是否缓存及实际分配数量不属于该等式。

### P11.13d.6 相等声明与边复用

[withDeclarations_eq](../Vnpm/Proofs/Tree.lean) 不依赖公理，证明完整声明列表相等时返回旧节点与总是覆盖列表的结果一致。Edge.share_eq 仅用 propext，说明任何旧边都不改变新边的结果。row_eq、reconnect_outgoing、reconnect_incoming 强化至任意旧边数组与任意旧表，仍仅依赖 propext、Classical.choice、Quot.sound。内存数字来自实际进程测量。

### P2.1 配置数字

- [Binary64 的证明](../Vnpm/Proofs/Binary64.lean)对应[配置数值路径](../Vnpm/Config/Numeric.lean)实际调用的[整数转换](../Vnpm/Data/Binary64.lean)。nearest_half、nearest_tie 和 nearest_minimal 检查给定正分母的半单位误差、中点取偶和最小绝对误差。order_bounds、scaled_bounds、round_finite 和 round_overflow_iff 涵盖正有理数的二进制阶、有效位、次正规下限和进位溢出。
- window_iff 和 center_value 核对精确中心、奇偶开闭区间和二次幂处的非对称边界。select_valid、select_none、select_minimal 分别处理可用、无解、固定间距下的最近值。choose_coarsest、no_coarser_grid 与 shortest_within 限定了最粗可行十进制间距和最终返回值落在区间内。证明覆盖当前函数的数值性质，尚未从 ECMAScript 规范完整推导字符串文法、跨进制的往返等价或引擎实现。负零与正零在当前配置表示中合并。
- 26 条新增定理均仅依赖 propext、Classical.choice、Quot.sound。Window.choose 按 Nat 递减的结构递归。内核清单另含编译器生成的递归辅助声明，源码不依赖外部浮点运算或编译器结果充当证明。

### P2.2 英文日期与时区

- [LegacyDate](../Vnpm/Proofs/LegacyDate.lean)的 14 条定理连接 [Before.parse](../Vnpm/Config/Before.lean)、[旧式时钟](../Vnpm/Config/LegacyDate.lean)和运行时使用的毫秒检查。clip_iff 对任意整数给出闭区间和不改值的充要条件。月份、年分界、日优先与年优先检验命名日期的实际字段，clock_bounds 把一天的上界等号限定在无 AM/PM 的 24 点。am_pm 给出相同时钟从上午到下午增加的精确毫秒数。
- resolve_offset 验证任意规则下带偏移的结果可逆，without_offset 连接原有本地时间规则。from_named 和 invalid_clock 检查组合与拒绝路径。numeric_priority、legacy_result 给出两类解析器的调用次序及返回值。全部仅依赖 propext、Classical.choice、Quot.sound。尚未证明分词覆盖 V8 的全部日期语法，日历换算和系统时区数据仍依赖 Std.Time。

### P2.3 URL 与 Unicode 标签

- [URL 的 19 条定理](../Vnpm/Proofs/Url.lean)验证端口成功与省略条件、IPv4 32 位界和八位组往返、IPv6 展开长度及最早最长零段的选择与边界。另验证文件盘符在任意后续分段下保留、非法地址拒绝、组件串接，以及 URL 选项与其他键在 checkedUrl? 的分流。
- [国际化域名的 17 条定理](../Vnpm/Proofs/Idna.lean)覆盖真实编码器的变长整数与任意后续字符的解码往返、单射、遍历计数、有限有序区间的二分选择、码位对索引、韩文字母组合、首位标记拒绝和标签分支。digit_spec 以内核归约证明全部 36 个字符，不依赖公理。IPv6.expand_iff 用 propext 与 Quot.sound。其余 34 条用 propext、Classical.choice、Quot.sound。
- 字符表的有序性、生成环境及与当前 Node 的行为一致性依靠生成检查与差分。单测在运行表的每个区间入口、前一位置和每一对规范组合上验证查找，枚举 IPv6 八组的全部 256 个零位置组合。尚无完整 Punycode 字符串解码定理、Unicode 规范等价证明或整个 URL 解析器的全称等价证明。

### P2.4a npmrc 的顺序与写入范围

- [Ini](../Vnpm/Proofs/Ini.lean) 针对实际 putValue 证明首次数组写入、标量提升与替换、已有数组追加、保留其他键和重复键位置。另验证忽略保留名称、分节行只改当前节及该节对象的更新、嵌套写入的叶值和同级保留、已改名的父级解析、空行、普通字段投影与文件结尾。
- 14 条定理逐项检查传递依赖，均为 propext、Classical.choice 和 Quot.sound。解析与写回可能改变注释、引号和空行，未声称任意文本往返相等。

### P2.4b 数组分节

- [IniArray](../Vnpm/Proofs/IniArray.lean) 验证填补空位精确删去同一路径的一个下标、增长超过预算会被拒绝、允许增长的区间标为空位，成功调整长度后保留前缀。setIndex 的成功结果长度为原长度和下标加一的最大值，新值可按原下标读回，原数组的其他下标保持不变。非 length 和非数字下标的具名属性不改变数组枚举。
- 12 条定理的 grow_bound 仅使用 propext，其余 11 条使用 propext、Classical.choice 和 Quot.sound。额度限制针对额外补位数量，尚未证明整个解析过程的内存上界。

### P2.4c 结构化值与诊断来源

- [Policy](../Vnpm/Proofs/Lifecycle.lean)为实际策略读取函数证明字符串成员充要条件、来源与逗号切分的双向追溯、绑定块顺序、另一层替换不影响本层和追加单字符串时的结果。覆盖重复项与空项，数组只读取直属字符串。五条定理均仅依赖 propext、Classical.choice、Quot.sound。后续的包规格解释和钩子执行另测。
- [IniLayer](../Vnpm/Proofs/IniLayer.lean)对实际值转换证明有序 JSON 往返和单射、数组内容、长度及指定下标，对分节证明 JSON 结构保留和不可直接转为字符串。多键读取成功要求对象与所有元素均可转换。环境导出排除对象，数组与逐项编码一致。
- 保留原 event_origin 命题。file_event_origin 证明文件诊断还能追溯到解析时的绑定或具体数组元素。无转换错误时所有元素进入检查，每个被送检的元素均通过转换前检查。另证非空有效数组重组及编辑副本赋值或删除后的查找。
- 18 条新增定理的 json_ofJson 和 ofJson_injective 不依赖公理，其余 16 条为 propext、Classical.choice、Quot.sound。递归有序 [JSON 相等判定](../Vnpm/Data/JsonEq.lean)及配置值的可判定相等仅用 propext。没有声称复杂对象的 JS 原型行为或 IO 操作完整等价。

### P2.5a 已选 scope 的规范化

- [ConfigScope](../Vnpm/Proofs/ConfigScope.lean)使用现有七层查找的充要条件，证明 normalizeScope 后有效值由同一层提供，其他来源保持原样，第二次归一化无变化。每层保留路径和读取时的原文。所选文件归一化后的待写文档在 scope 位置返回新值，其他键的查找与原解析结果相同。
- 11 条新增定理均仅使用 propext、Classical.choice 和 Quot.sound。磁盘检查和写入之间的竞争窗口仍在。

### P2.5b 配置写入目标与显式 undefined

- [ConfigLocation](../Vnpm/Proofs/ConfigLocation.lean) 证明目标状态逐键、逐层及完整合并后的一致性，全局标记对位置的作用与清除行为，可写来源的充要条件和无效位置时实际 mutate 等于错误处理。对给定优先级下的显式 undefined，标量读取保留值且公共 JSON 中无该键。序列中的 undefined 对应原位置，JSON 编为 null。
- [IniLayer](../Vnpm/Proofs/IniLayer.lean) 的数组来源定理推广到可含 undefined 的槽位，原有 JSON 数组往返、索引、诊断和导出定理仍逐个核对。json_ofJson 和 ofJson_injective 现需 propext 与 Quot.sound。14 条新增及 19 条复核定理的 #print axioms 均限于 propext、Classical.choice、Quot.sound 的子集。错误分派等式不证明 IO 的文件系统效果，另用 [Tests/Edit](../Tests/Edit.lean) 及命令差分检查。

### P2.6a 默认前缀

- [ConfigPrefix](../Vnpm/Proofs/ConfigPrefix.lean) 对实际 stagePush 证明有根路径与既有路径栈等价。对相对路径，证明逐步规约保持有效分量，从任意基础目录栈回放规约后分量与直接执行原分量等价。另证路径字段与有效前缀带根且再次规范化不变，显式覆盖、win32、暂存与默认来源各自的取值。
- PrefixSource.dest_iff 和复核的两个 [API 选择定理](../Vnpm/Proofs/ApiConfigLoad.lean) 无公理依赖。其余 13 项只依赖 propext、Classical.choice、Quot.sound。路径栈性质不涉及符号链接或实际 Windows 文件系统。

### P2.6b Windows 目录

- [WinPath](../Vnpm/Proofs/WinPath.lean) 的 12 条定理覆盖盘符不变、外来驱动器的排除、指定根与设备后不受先行参数和当前目录影响、跨盘缺少当前目录时从根开始、分量规约及实际 modulesFor 的目录结构。
- 用内核化简 node_modules 的实际字符解析结果，再套用一般单分量追加定理。全部定理只依赖 propext、Classical.choice 和 Quot.sound。未证明所有 Windows 拼写的解析与 Node 等价，也未证明原生文件系统的行为。

### P2.6c 配置与终端

- [Progress](../Vnpm/Proofs/Progress.lean) 的 15 条定理覆盖终端和 CI 对默认值及实际显示的影响、颜色的独立开关、扁平化对终端与日志目标的保持、编辑器成功与失败、最终格式化后输出和状态、静默及重定向。编辑模板注释定理推广到两个进度默认值。
- 新增定理和 9 项受影响证明的 #print axioms 共 24 项，全部只含 propext、Classical.choice 和 Quot.sound。终端设备、进程时序和实际控制字节另行比较。

### P2.6d 命令的两路颜色

- [CommandColors](../Vnpm/Proofs/CommandColors.lean) 证明脚本 commandEnv 中只有一个 COLOR，自动着色时由 stdout 决定。另证两路着色互不依赖，diff 颜色与配置的关系、stderr 不影响补丁选项与脚本列表，机器可读脚本列表不受两路终端状态影响。9 项均只含 propext、Classical.choice、Quot.sound。

### P2.6e 查询与预览终端

- [RegistryColors](../Vnpm/Proofs/RegistryColors.lean) 证明 view 的 JSON 投影与错误分支，outdated 的退出条件和机器输出，search 的 JSON 与分隔字段，安装摘要、安装警告、归档重试及 exec 提示的流依赖。基于定义相等的互不干扰仅断言修改另一路终端不会影响指定函数。额外通过 [Lean 测试](../Tests/RegistryColors.lean) 检查相关颜色、控制序列和报错。14 项 #print axioms 仅含 propext、Classical.choice 和 Quot.sound。

### P2.6f 进度计时

- [Spinner](../Vnpm/Proofs/Spinner.lean) 证明首帧与启动延迟、索引和字符范围、更新期限、定时回调维持不变量、输出时提前或到期的行为、回绕、暂停恢复和关闭，另证明编辑器即时重画字节保持一致。18 项中 2 项无公理，13 项只用 propext 和 Classical.choice，另 3 项也用 Quot.sound。时钟、调度与实际终端设备不在证明范围。

### P2.6g 终端写入

- [DisplayWrites](../Vnpm/Proofs/DisplayWrites.lean) 通过换行拆分和重组证明 messages 的连接等于原串，再证明输出计划的日志总和、标准输出和退出码不变，普通输出保持格式化语义，没有匹配尾注时不会移动日志。5 项 #print axioms 均只含 propext、Classical.choice 和 Quot.sound。定时任务、互斥锁、前台进程和终端设备依赖 Lean 运行时与宿主。

### P2.6h 查看器输出

- [Viewer](../Vnpm/Proofs/Viewer.lean) 对实际 viewerResult 证明成功、不可用时的地址回退、帮助显示一致性、非 127 状态传递、错误内容和普通输出。另证浏览器选项接受下一个长参数的词法分支。7 项 #print axioms 仅含 propext、Classical.choice、Quot.sound。外部程序行为由受控测试观测。

### 依赖选择和首次错误

`Vnpm/Proofs/DependencyRules.lean` 证明生产条件产生实际追加动作、可选依赖严格比较、追加成员充要条件、有效排除集合与包含集合互斥、文件标量回退、追加错误先于集合错误、筛选失败以及任意后续来源保留首个错误。11 条新增定理逐条检查，仅依赖标准逻辑基础。`lake build`、`lake test` 及 `scripts/check_proofs.py` 通过，1,273 个模块、52,501 项内核声明、4,392 条声明式结论。JS 的对象转字符串规则仍由对应输入的差分测试验证。

### 跨来源的依赖配置

`Vnpm/Proofs/DependencyLayers.lean` 的 11 条新定理检查写回数组、仅改变继承数组所属来源、当前层覆盖、生产环境启用的充要条件和后续来源的保持性，及 `commandEnv` 对生产模式和原值的两种处理。逐条检查仅有标准逻辑基础。构建、单测及清点通过，1,274 个模块、52,535 项内核声明、4,403 条声明式结论。没有把父层收到的追加直接当作触发生产环境的条件。

### Git 引用与版本别名

`Vnpm/Proofs/GitRefs.lean` 的 9 条定理覆盖原始名与短名写入、剥离记录、无关别名、最后赋值、已知名字与未知表达式、提交复核成功后等于所选 ID。仅依赖标准逻辑基础。构建、单测和清点通过，1,275 个模块、52,550 项内核声明、4,412 条声明式结论。Git 返回的对象内容和名称仍由系统 Git 负责。

### 检出时的换行转换

`Vnpm/Proofs/GitAttributes.lean` 共 11 条定理，覆盖 NUL 分隔记录的路径、禁用条件、混合行与 NUL、输出列表逐字节规格、长度、超预算拒绝和成功转换的容量守恒。转换只会在单独的 LF 前插入 CR。逐条检查仅依赖标准逻辑基础。构建、单测及清点通过，1,277 个模块、52,710 项内核声明、4,423 条声明式结论。未证明 Git 的属性解析和外部进程。

### Git ident 标记

`Vnpm/Proofs/GitIdent.lean` 的 9 条定理覆盖短标记识别、换行复位、合法替换的充要条件、每步前进、未匹配区间原样复制与写入、收尾及展开上界、剩余容量和后续换行转换。另复核两条属性证明，均仅依赖标准逻辑基础。构建、单测和清点通过，1,279 个模块、52,880 项内核声明、4,432 条声明式结论。未对 Git 自身的对象 ID 计算或所有缓冲策略给出等价证明。

### Git 属性的临时查询

`Vnpm/Proofs/GitAttributeRules.lean` 证明可写规则的每个路径片段受限且无 .git，选择结果来自原树，换行复位，非属性状态字节不变，替换必须对应目标键和指定值，以及完整遍历保持长度。7 条定理传递依赖限于标准逻辑基础。Git 匹配和文件系统临时目录隔离仍属外部假设。构建、单测、1,281 个模块、52,975 项内核声明和 4,439 条结论清点通过。

### Git 工作树宽字符编码

`Vnpm/Proofs/GitEncoding.lean` 核对 16 位字节顺序、16 位数值重组、补充平面的代理对范围及还原、32 位长度、字符遍历与预留尺寸一致、非法输入和余额，以及编码字段的路径与类型。扩展 `prepare_bound` 到标记、换行、编码三步。11 条新增结论和 2 条复核结论均只依赖标准逻辑基础。构建和单测通过，清点 1,283 个模块、53,057 项内核声明、4,450 条结论。尚未证明整个编码器与 Git 的等价性。

### Git 单字节编码及 UCS 限制

`Vnpm/Proofs/GitLegacyEncoding.lean` 检查 ASCII 不变、Latin‑1 字节值充要条件、Windows 的 C1 与 Latin‑9 被占码点不可表示。归纳证明单字节转换失败当且仅当有字符不可编码、失败丢弃整个前缀、成功长度等于字符数且不大于原始 UTF‑8 字节数。余额证明接入三步转换。11 条新增结论和 1 条复核结论只有标准逻辑基础依赖。构建、单测、1,285 个模块、53,138 项内核声明、4,461 条结论清点通过。

### 包文件范围

`Vnpm/Proofs/Brace.lean` 对实际展开使用的项数和取值函数证明起点、索引界限的充要条件、值域、首个越界值、相邻距离和下标不重复。另证明无需展开的模式保持原样，编译结果来自某个展开项且保留匹配开关。复核选中项和补丁排除，共 10 条定理仅依赖标准逻辑基础。构建、单测及 1,287 个模块、53,154 项内核声明、4,469 条结论清点通过。

### files 相对路径

`Vnpm/Proofs/PackageGlob.lean` 对点段、可消除的父段、保留的递归段、相对路径边界、目录限定给出证明。回退产生的目录恰是清单中匹配目录的父目录，归纳至编译完成后仍只有根和这些目录的父目录。8 条新增与 3 条已有的选取、补丁和路径结论均只依赖标准逻辑基础。构建、单测及 1,289 个模块、53,246 项内核声明、4,477 条结论清点通过。

### 扩展通配符

`Vnpm/Proofs/ExtGlob.lean` 证明不跨路径段、通配可达位置、否定排除的充要条件、已见位置保留、无进展时的停止结果、重复的初始匹配、备选分支的并集和输入长度上界。对实际执行的表达式结构做归纳，核对原子、顺序、重复和否定。14 条定理只有标准逻辑基础依赖。构建、单测及 1,291 个模块、53,473 项内核声明、4,491 条结论清点通过。未证明解析器与外部 JS 正则生成器的完整等价。

### 文件顺序与记录保留

接口解码另有 4 条定理。`index_iff`、`indices_exact` 约束接受的非负整数及整行槽位，`reply_count`、`reply_perm` 保证从 JSON 到排序结果的行数和元素保留。只假设解析出的 JSON 值，未证明文本解析器或 ICU 排序表的实现。

`Vnpm/Proofs/PackageOrder.lean` 证明排序权重范围的充要条件、比较传递性及完全性、结果有序、相等权重对保持相对顺序、行数相等、重排是原列表的置换、报告计数及总字节不变。11 条新增、3 条复核结论只依赖标准逻辑基础。构建、单测及 1,294 个模块、53,582 项内核声明、4,502 条结论清点通过。未对 ICU 表和外部进程行为作形式化假设之外的断言。

### P2.8a 虚拟工作区

[WorkspacePattern](../Vnpm/Proofs/WorkspacePattern.lean) 在执行所用的路径状态与锁文件过滤器上证明逐段来源、字面匹配、双星对隐藏和普通名字的转移、空状态不复活、完成条件、相邻排除的保留、虚拟成员充要条件和否定规则的排除性。证明追加的最后一个键值一定入表且同键返回值唯一。与 [Arborist 重纳入](../Vnpm/Proofs/ApiArbWorkspaceMap.lean) 共享执行函数。11 条新定理与 3 条复查定理仅用标准逻辑基础。未证明 JavaScript 正则和完整锁文件装载等价。

### P2.8b 目录优先级

[工作区定理](../Vnpm/Proofs/Workspaces.lean) 保留原 `order_sound`，新增最终分组的充要条件、路径来源、禁止父段与依赖目录、负向规则排除、无双星时的前缀条件、可见尾部、下一层目录的转移来源和空状态剪枝。复查路径步进公理，15 个检查仅依赖标准逻辑基础。文件系统返回内容和上游 partial 算法的完整等价仍为外部证据。

### P2.8c 英文名次

[PackageOrder](../Vnpm/Proofs/PackageOrder.lean) 新证工作区名次只接受两个零和合法路径名次，比较等价于末列的非严格排序。[grouped_ranked](../Vnpm/Proofs/Workspaces.lean) 由 `ranked_perm` 与分组充要条件推出任意通过校验的名次不会改变输出成员集合。10 条定理仅依赖标准逻辑基础。排序表的区域正确性依据差分，未在 Lean 中验证 ICU。

### P2.8d 工作区过滤器

[WorkspaceSelection](../Vnpm/Proofs/WorkspaceSelection.lean) 新证命中条件、按名或解析路径选中、父目录模式命中、空结果错误的充要条件及根开关启用时首名和后续去重。复查 `matching_iff`、成功非空和关闭根开关时的来源保证。九项仅用标准逻辑基础。未证明 POSIX 与 Win32 路径等价。

### P2.8e 工作区读取失败

[WorkspaceError](../Vnpm/Proofs/WorkspaceError.lean) 证明清单可归一化的充要条件是对象或数组且成功结果为原输入。另证假值拒绝、目录退出码 235 的充要条件、全部提前失败均为非零退出且标准输出为空，内容错误保留原因，解析和声明代码分类。8 项公理审查仅用标准逻辑基础。文件元数据与错误来源由操作系统返回。

### P2.8f 工作区键

[WorkspaceKey](../Vnpm/Proofs/WorkspaceKey.lean) 新证目录回退和非空字符串原样保留、对象按来源区分、数字和同形文本键不同、数字键筛选只能通过路径或父目录、以键建表的最后赋值与函数性、命名与匿名缓冲、非对象优先。原成功校验的唯一性和选择器定理改用实际键类型。22 条公理审查仅用标准逻辑基础。外部原型、代理对象及 JSON 之外的输入不在这些定理内。

### P2.8g 目录遍历

[WorkspaceWalk](../Vnpm/Proofs/WorkspaceWalk.lean) 的 8 个定理覆盖单步来源、开头和内层双星、剩余状态长度上界、每次沿链接继续必然变短、常规匹配为空时链接也为空。均仅依赖标准逻辑基础。证明不依赖链接的目标树无环，实际遍历另有 512 层上限。目录类型与链接观测的一致性属于文件系统假设。

### P11.13f 批量缓存探测

[Unpack 的六个定理](../Vnpm/Proofs/Unpack.lean) 检查 [解包执行路径](../Vnpm/Runtime/Unpack.lean)。`probe_paths_iff` 刻画启用查找、存在声明摘要且候选属于最强算法的可表示内容路径。`probe_lookup` 和 `cold_stays_closed` 保证探测无法重新开启一次已经关闭的查找。`probe_preserves_request` 保留目标、来源、摘要及策略位。`probe_checked`、`probe_reject` 对命中与未命中两个分支都保留解包授权的摘要约束。逐一检查公理，只使用标准基础。磁盘观察、外部摘要实现、并发和最终字节写入不在这六条证明内。

### P6 / P11.13g peer 警告

[PeerReport](../Vnpm/Proofs/PeerReport.lean) 中九个定理涉及放置时的入边来源、指定入边、正深度可见数量、实际剩余条目提示的充要条件、UTF-16 名单的长度与截断边界，以及 [Reify.peerWarnings](../Vnpm/Runtime/Reify.lean) 对列表拼接和 error、silent 日志级别的处理。公理检查只见标准基础。这些定理不保证跨文件系统的日志行为或整个依赖图的最优性。

### P6 / P11.13h 冲突来源与拒绝

[PeerFailure](../Vnpm/Proofs/PeerFailure.lean) 以 `Tree.edgesIn` 的实际哈希表查找及两次折叠为依据，证明每棵树的节点数与最大入边数受完整报告深度约束。每条分支至多消耗节点总数的前提下，所有保留的入边和显式见证均能显示，不会产生剩余摘要。另证候选拒绝保留原请求与当前节点、错误码和退出值恒定、静默时无 stderr、保存失败时 JSON 仍有正文、成功时追加经处理的路径。[Progress](../Vnpm/Proofs/Progress.lean) 保留诊断记录。九个公开定理的传递公理只见标准基础。路径稳定性、文件系统独占创建语义、时钟与整个递归渲染等价性仍在证明范围之外。

### P6 / P11.13i 预取队列

[Manifests](../Vnpm/Proofs/Manifests.lean) 中的七个新增定理用于实际 [Session.prefetch](../Vnpm/Runtime/Manifests.lean) 调用的队列与等待决策。每一步返回的请求加剩余队列严格等于原队列追加新请求，未满时不发出首项，队列长度保持在容量以内，单槽立即服务。只有通过来源检查、确实需要加载的请求才占用读取位置。完整元数据的注册表加载等待当且仅当相应文档键缺失。公理检查仅见标准基础。完成时机由串行传输按入队顺序模拟，未证明与任意并发调度下的请求序列相同。

### P7 / P11.13j 解包次序

[RegistrySource](../Vnpm/Proofs/RegistrySource.lean) 对 `atRoot` 的父节点查找作双向刻画，证明强制选项保留整个访问次序，常规队列等于两个稳定分组，两种队列都只含有目标节点的变更。沿用并重新证明原有的请求排列定理，补充两个组分别保序的定理。七条定理的公理依赖均为标准基础。证明不覆盖异步目录检查与网络传输的实际完成次序。

### P5 / P11.13l 包读取

[PackageRead](../Vnpm/Proofs/Http.lean) 的七个定理用于 [curl 客户端](../Vnpm/Runtime/Http.lean)选择、准备和解释传输的实际函数。满足条件必为无代理、无客户端身份、无写入、未指定本地地址、无查询串的 HTTP 请求。所有头通过现有字段检查和敏感键排除，必能构造既有 curl 配置，超时可无损转为 UInt32，字段顺序保持。解码成功当且仅当传输码为零且既有解析器返回对应响应。传输失败的结果与已收字节无关。七项只依赖标准逻辑基础。未证明 libcurl、FFI、命令行进程与网络环境等价，见[原生边界](NATIVE.md)。

### P4 / P6 / P11.13n 依赖声明

[Declaration.read_input、read_result 与四条节点定理](../Vnpm/Proofs/Tree.lean)检查 [Index.build](../Vnpm/Graph/Tree.lean) 采用的清单、作用域、链接分支和错误分支。无论旧记录来源为何，重用后得到的声明结果都等于 Dependency.collect。与目录缓存组合后，重新放置并收集的完整节点或错误保持一致。清单判等使用标准 `withPtrEqDecEq` 和原有结构判等，类型为具体的有序 JSON，逻辑上直接按结构判等。内核审计只见标准逻辑基础。此处尚未给出整个索引构造及变更流程的等价性证明。

### P4 / P6 / P11.13o 祖先查找

[Tree](../Vnpm/Proofs/Tree.lean) 证明任意父目录序列上逐层查找与先构建候选列表再取首个现存节点相同。双向刻画命中的位置与更近的失败项，更新现有节点存在及未命中证明。[ResolverRelations](../Vnpm/Proofs/ResolverRelations.lean) 证明投影后的子节点和原按层搜索结果相等，包括来源和目标缺失。共复核七条定理的公理依赖。

### P4 / P6 / P11.13p 新位置与绑定

[AppendState](../Vnpm/Graph/Tree.lean) 索引于目标 Index 和实际出边表，携带旧节点上层路径集合的覆盖、非链接性、位置对应现存节点、出边符合绑定规则的证据。改写节点或出边无法直接沿用该值。[增量路径](../Vnpm/Graph/Append.lean) 中 13 条公开定理及一个列表引理约束真实查找、边刷新和插入。证明在新位置不存在且旧位置有效时其他包名查找与绑定不变，刷新等同于新索引完整连接的逐位置出边及完整入边，保留所需证据。还证明合格新增位置不改变旧节点的祖先计算，成功插入的节点确实位于新位置且不是链接。公理依赖限于标准逻辑基础。并未证明整个 Index.build、所有变更或 Arborist 算法等价，旧式策略、覆盖规则和错误顺序仍依赖差分。

### P4 / P6 / P11.13q 来源索引

[Owners](../Vnpm/Graph/Owners.lean) 使用更新前的值构造每个被替换的条目，证明批量替换结果对每个键的含义、重复键注册、按遍历顺序收集的精确结果以及位置检查的充要条件。[Append](../Vnpm/Graph/Append.lean) 证明追加后位置和遍历成员仍相同、旧请求名称不变、索引次序与声明相符，所有被影响的来源必在索引中。更新出边查找的证明，重新检查含上述八条新增定理的 21 条公开声明。仅依赖标准基础。

### P4 / P6 / P11.13r 入边

[Incoming](../Vnpm/Graph/Incoming.lean) 从实际双重遍历证明每个目标的结果为按节点顺序串接其匹配边，空时查找返回 none。槽名条件与 `Index.resolve_iff` 给出绑定目标的安装名，因而可排除未声明该名称的来源。证明追加一个节点的出边表在所有目标上的效果。[Append](../Vnpm/Graph/Append.lean) 验证新旧安装名索引、不同名的旧边保持不变，并用依赖类型约束更新后的入边表。`inserted_edges` 对成功的 `tryInsert?` 同时证明任意位置的入边和出边与在结果索引上调用 `Tree.connect` 的查找完全相等，包括无记录、重复项和顺序。该定理不比较哈希表内部布局，也不等于证明全部放置决策。复核 20 条定理仅依赖标准逻辑基础。

### P6 / P11.13s 跨轮排序

[排序实现](../Vnpm/Resolver/Requirements.lean) 使用依赖哈希表，将值约束为对应完整路径的排序键。证明缓存返回值、排名列表及新增的路径集合。任意已有缓存下，排序与原始比较器的稳定归并排序相等。[出队结论](../Vnpm/Proofs/Ideal.lean)同时刻画空队列、补入链接后的选择、剩余位置、已访问集合与尚待处理的链接。沿用 [Arborist 工作区接口](../Vnpm/Proofs/ApiArbIdealBuild.lean) 的有效成员证明。9 条相关定理均仅依赖标准逻辑基础。

### P2.9a 权限掩码的数值转换

[Umask](../Vnpm/Proofs/Umask.lean) 证明原字符串返回当且仅当词法分析失败，解析结果小于 2^53 时精确，特别地覆盖全部许可权限位。对任意成功解析的输入，刻画返回有限值或正无穷与 Binary64 转换结果的关系。[Validation](../Vnpm/Proofs/Validation.lean) 证明正负无穷的两条诊断事件及权限掩码溢出特例。7 条定理仅依赖 Lean 标准逻辑基础。转换定理复用现有数字实现，对任意长输入与 V8 逐位一致的独立证明仍开放。

### P2.9b 赋值分词

[Edit](../Vnpm/Proofs/Edit.lean) 从实际 `pairs` 递归方程分别推出含等号、分离值和缺值三种消费结果，并证明每项消费一到两个参数。证明空白串去掉两端后为空、两端非空白的字符串保持原样，以及空白赋值后查找该键为空。7 条定理依赖均在许可集合内。分词以 Lean 字符串拆分结果为前提，合并同名键的查找性质另行验证。

### P2.9c 从哈希表到赋值结果

- [Json](../Vnpm/Proofs/Json.lean) 对产品 `objectIndex` 从右端追加输入归纳。证明哈希表的可见键和最后值、两个桶与首次出现列表的对应、排序前后排列、唯一性和数值次序。`object_lookup` 允许查询不存在的键，也区分值为 JSON null 的键。索引分类以 `Json.index?` 为准，未在这里证明该字符解析器与 JS 的全部等价性。
- [Edit](../Vnpm/Proofs/Edit.lean) 将唯一性与倒序查找传递给 `keyValues`，再应用实际 `edit` 的成功分支推导 `edit_lookup`。未出现的键取原值，末次空赋值删除，非空赋值保留原文。共 22 条定理的公理依赖仅为标准逻辑基础。文件替换和解析失败不在成功分支结论内。

### P2.9d 编辑器分词

[Editor](../Vnpm/Proofs/Editor.lean) 对任意分隔位置证明两侧分词结果拼接，推出任意长度连续空白不产生额外参数。全为空白的命令不会生成调用，非空无分隔符的词保留原字符，含首个分隔符的调用精确保留程序名和末路径。新增 6 条及原路径定理只依赖标准逻辑基础。进程执行和退出状态由隔离差分检验。

### P2.9e 显示顺序和配置首错

- [Json.object_member](../Vnpm/Proofs/Json.lean) 给出输出键值对来自输入的证明，依此重新验证 [公开字段过滤](../Vnpm/Proofs/Display.lean) 和 [未定义值隐藏](../Vnpm/Proofs/ConfigLocation.lean)。补充 JSON 数字索引有序和唯一、ASCII 排序保持排列和成员。Unicode 文本使用原顺序的键或待编辑行，通过标准输入交给无继承环境的本地 Node 计算排名，返回的行数、索引范围与重排由现有 `PackageOrder` 检查。ICU 与 ASCII 权重表的一致性由测试覆盖，未证明所有 Unicode 版本的排序。
- [分层错误](../Vnpm/Proofs/DependencyRules.lean) 证明字符串模板判定、空值诊断、首个失败字段及工作区刷新，复核错误与生产模式保持。首次构建暴露 `source_production` 漏掉无须修改依赖列表的分支，保持原命题补证。[prepare](../Vnpm/CLI/Dispatch.lean) 的 `failed_flatten_stops` 证明合并错误时调度结束、退出码 1，允许更早的日志等级或类型错误决定消息。20 条定理复核通过。

### P11.14a 缓存准备与提前退出

[Trace](../Vnpm/Proofs/Trace.lean) 刻画选择缓存路径的充要条件。版本请求、分层配置失败及扩展来源不合规均不选择目录。调度和准备目录使用同一个 `setupFailure`，继续证明失败不会进入命令。六条定理仅依赖标准逻辑基础。创建目录和文件系统错误属于 IO 边界，依靠隔离测试核对。

### P2.9f 日志错误的可见范围

- [错误事件](../Vnpm/CLI/TraceError.lean)使用实际系统异常，已知类型映射为带操作、位置和错误码的诊断，未知类型保留原生文本。[8 条定理](../Vnpm/Proofs/Trace.lean)核对失败事件的双向来源与内容、非详细级别不输出、失败记录不改变计时表、清理诊断与开关、清理记录不带终端样式、可选样式不影响落盘内容及关闭颜色的终端。traceErrAx 均只依赖 propext、Classical.choice、Quot.sound。文件系统返回的异常、平台编号、目录状态及系统时钟仍属外部假设。

### P2.10a 派生配置

- [ConfigDerived](../Vnpm/Proofs/ConfigDerived.lean)约束实际 `assign`、`projectKey`、`project`、`applySource` 和 `Install.strategy`。覆盖写入值与未涉及项的读回、原始 INI 字节保持、合法派生目标、精确版本前缀覆盖、后出现的两种旧策略，以及局部安装执行显式 hoisted 或 nested 的条件。配置合法性、npm 的底层对象枚举和文件系统仍需外部对照。derivedAx 核查新增 15 条公开定理及 [DependencyLayers](../Vnpm/Proofs/DependencyLayers.lean) 两条原定理，均只依赖 propext、Classical.choice、Quot.sound。

### P2.10b 选项开关

[ConfigSwitches](../Vnpm/Proofs/ConfigSwitches.lean) 的 11 条定理关联真实层查询、可见性和工作区错误函数。任意数组和分节可触发 force 警告但不能满足显式布尔真，非空筛选数组（含空槽）触发工作区，缺 length 的分节不增加筛选。证明了 false 与 null 同时出现时的构造错误、执行时的空值错误和启用全部工作区时的短路。实际命令嵌套计时及文件写入由差分验证。

### P2.10c 路径与地址

[ConfigFileTypes](../Vnpm/Proofs/ConfigFileTypes.lean) 新增 9 条结论，覆盖类型比较、CLI 字段与非路径保留、两类路径补全、路径对象的拒绝、替换地址转换失败、地址作用域成功回溯和分节报错。作用域建立复用现有 URL 子集，未声称实现完整 WHATWG URL。

### P2.10d 文件日期与本地显示

[ConfigDateInput](../Vnpm/Proofs/ConfigDateInput.lean) 的 13 条定理涉及无效日期和负年份诊断、日期数组转换只应用一次、原始文本和位置保留、替换及其他键不受影响、未验证数组不触发时间显示、空槽和错误日期、返回列表长度及类型错配。输入时间值由 [Before](../Vnpm/Config/Before.lean) 和本地时区规则产生。ICU 字符串内容、时区数据库和进程传输仍属于信任边界。

### P2.10e 首个配置错误与退出

[ConfigSetup](../Vnpm/Proofs/ConfigSetup.lean) 新增 12 条定理，证明路径类型、忽略关闭的文件选项、同层日期、字符串搜索词、错误码在后续层中保持、导出检查的充要条件、启动错误的先后和阻止缓存准备。[DependencyRules](../Vnpm/Proofs/DependencyRules.lean) 的首个失败位置和生效错误现在同时约束消息和代码，[命令派发](../Vnpm/CLI/Dispatch.lean)的停止定理绑定到实际返回的错误。连同既有消息保持和缓存定理复查 21 条依赖。

### P2.10f 配置文件与启动日志

[ConfigPaths](../Vnpm/Proofs/ConfigPaths.lean) 的 18 条定理覆盖首赋值、后续分层、前缀计算、文件路径的充要条件、数组与布尔值的源身份、拒绝写入和日志错误对分派的影响。复核 [ConfigSetup](../Vnpm/Proofs/ConfigSetup.lean) 和启动分派相关的 6 条定理，导出阶段要先求动态默认路径。共 24 条的 `#print axioms` 结果只出现 `propext`、`Classical.choice`、`Quot.sound`。这些性质约束实际选择函数和决策结果。文件系统、原版调用栈、日志时序与编辑器进程由差分另验。

### P2.11a 环境字段

[EnvironmentInput](../Vnpm/Proofs/EnvironmentInput.lean) 的 15 条定理覆盖空值跳过、末次赋值、重复键顺序、名称合并后的唯一性、绑定来源、列表切分、空值显示与诊断名称。复核 [ConfigLocation](../Vnpm/Proofs/ConfigLocation.lean) 的 `Layers.hidden_undefined`，保留原命题并用带来源的查询结论证明显示结果。16 条均仅依赖 Lean 的三项标准逻辑基础。操作系统返回环境变量的顺序和上游的字符串规则由实测约束。

### P2.11b 日志保留上限

[LogLimit](../Vnpm/Proofs/LogLimit.lean) 的 14 条定理覆盖输入分类、非数、精确整数分支、清理数量上界、候选资格、版本和转换错误顺序。对 [ConfigPaths](../Vnpm/Proofs/ConfigPaths.lean) 的目录拒绝路径同时检查限额转换的优先级。复核 20 条声明的传递依赖，只有标准逻辑基础。文件系统实际行为、JS 引擎及任意浮点输入的完整等价性仍需独立验证。

### P2.11c 配置文件错误

[CaFile](../Vnpm/Proofs/CaFile.lean) 新增 11 条定理，检查缺失文件、非目录、链接循环、来源附加信息、首项错误、可读路径、错误号到进程状态的映射和最终分派。原有 `failed_flatten_stops` 对每种错误给出对应状态，一般错误和参数类型错误仍由定理保证为 1。复查 15 条声明，传递依赖限于标准逻辑基础。文件元数据、打开操作及宿主系统错误类别属于 IO 信任边界。

### P2.11d 项目 prefix 提示

[ConfigMessages](../Vnpm/Proofs/ConfigMessages.lean) 的八条定理检查原始键缺失、布尔值、文本、空值，以及实际加载消息中项目路径出现的充要条件、次数、相对位置及静默过滤。逐项检查依赖，仅含标准逻辑基础。消息的实际字节和 ANSI 颜色另作 CLI 比较。

### P2.11e 互斥规则

[ConfigConflicts](../Vnpm/Proofs/ConfigConflicts.lean) 对不允许跳过的输入证明互斥检查成功的充要条件。分别约束较早来源的所有键和当前来源内所有有序对。另证明环境首项冲突的两个分支、保留原始声明、拒绝传播及成功加载只写入对应层。八条新声明和四条已有声明只依赖标准逻辑基础。

### P2.11f 命令行形态与动态路径

[CliInput](../Vnpm/Proofs/CliInput.lean) 的 13 条定理证明保留最早的自有属性位置和末值、已固定默认层的稳定性、首个与第二个写入的去向、普通对象的键排序、列表与标量的分支、已知键不变及未知键声明保留。连同首次赋值及环境来源等共检查 17 条声明，传递依赖限于标准逻辑基础。既有环境空值和文件空值的结论保持，分别覆盖数组项和标量。

### P5 Git 多字节编码

[GitCodePage](../Vnpm/Proofs/GitCodePage.lean) 证明 ASCII 路径直接输出、四字节指针的数字范围及反算、每种编码宽度和写入增量一致，并将该等式提升到整串。计数失败当且仅当存在无映射的字符。非法 UTF‑8 或不可表示的文件保留原字节及余额，可表示时失败恰好对应余额不足。成功时净增长与扣除字节相等，模块余额不变。此结论接入 [GitLegacyEncoding](../Vnpm/Proofs/GitLegacyEncoding.lean) 的实际分派。表与平台的对应关系由全标量差分检查，不属于上述证明的结论。

### P5 日文与韩文多字节序列

[GitCodePage](../Vnpm/Proofs/GitCodePage.lean) 将直接写入定理推广到每张表的连续恒等前缀，并保留整个 ASCII 区间恒等时的原性质。前缀以外的字符按实际表索引解码。对双字节及三字节范围，证明解码所得的字节按高位优先重新组合后等于原单元，覆盖 EUC‑JP 的三字节输出。表中所有字符的具体值和前缀由检查器复核。

### P5 空映射和不可表示字符

[GitCodePage](../Vnpm/Proofs/GitCodePage.lean) 证明单字节映射的反算、空与缺失标记的各自充要条件，以及缺失平面、块均返回无法表示。对任意前缀与后缀，移除一个空映射字符不影响整串写入结果，包含写入失败的情形。

### P5 连续区间与离散块

[GitCodePage](../Vnpm/Proofs/GitCodePage.lean) 分别证明两级连续映射按平面内或块内偏移得到相应的四字节序列，且离散块按一基编号定位到对应的 24 位单元。配合缺失平面和缺失块的定理检查三种索引分支。四字节反算另有合法指针范围前提。

### P5 旧字符集过滤和 UCS‑4 输入

- [GitLegacyEncoding](../Vnpm/Proofs/GitLegacyEncoding.lean) 证明标签范围、单字节折叠与过滤的等价、未过滤字符导致失败的充要条件、剩余字符次序、超出基本平面的回退和 UCS‑2 按原始字节数扣减余额。原先把所有无单字节映射的字符都视为失败，已根据检出证据将标签的空映射单独建模。
- [GitUcs4](../Vnpm/Proofs/GitUcs4.lean) 证明起始字节拒绝区间、待收续字节数量、非末尾和末尾续字节的处理、完成值排除代理区且小于 2³¹、截断拒绝、计数与实际输出大小一致、失败回退和成功时预算守恒。与特定 Git 及 glibc 的整体一致性仍由差分检查。

### P2.12a 逐次赋值

[校验恢复](../Vnpm/Proofs/Validation.lean) 证明标量保留规则、列表数组为空时维持空数组，以及输入仍包含该键而校验后所有项被拒绝时，实际编辑层会保留该列表标量的 undefined 绑定。证明使用命令调用的 `restoreArrays` 和 `validatedGroup`。

### P2.12b 分节、数组元素和诊断来源

[IniLayer](../Vnpm/Proofs/IniLayer.lean) 证明数组元素出现当且仅当来自实际非空位元素，插入空位不改变参与校验的序列，数组重建保留各位置的 JSON 投影和分节身份，直接赋值记录对应索引，标注不改变长度。分节的转换失败、文件校验条目和每条诊断的来源均连接到执行函数。另检查[日期视图](../Vnpm/Proofs/ConfigDateInput.lean)的替换条件和[文件参数](../Vnpm/Proofs/ConfigPaths.lean)的错误路径。尚无完整 JS 原型或任意嵌套 INI 的等价证明。

### P2.12c 排除列表的转换

[ConfigSetup](../Vnpm/Proofs/ConfigSetup.lean) 证明数组的展开失败恰由不能转换的元素决定，任意位置的分节会失败，任意长度的全空位数组可以通过该步骤。复核首个错误在选项和配置层之间的传递，不推及后续 glob 匹配。

### P2.12d 点分节失败传播

[IniArray](../Vnpm/Proofs/IniArray.lean) 证明显式 null 设置叶子和读取子节点时的不同错误、普通对象和数组对子调用错误的传递、已定义的 null 索引失败且原数组不变。[Ini](../Vnpm/Proofs/Ini.lean) 证明顶层查找命中 null 时嵌套操作返回对应错误，读行时出错后任意剩余行不改变读取器。文件写回边界以 CLI 快照另验。

### P2.12e 长度与索引边界

[IniArray](../Vnpm/Proofs/IniArray.lean) 对长度转换给出精确的 32 位无符号范围，证明无效长度、整数越界及对象转换错误不修改原数组，成功时长度等于解析值。证明数组转换失败等价于存在失败成员。[Ini](../Vnpm/Proofs/Ini.lean) 证明带括号或普通 length 行都向数组提交原值。嵌套错误传播覆盖普通赋值与分节两种来源。

### P2.12f 分节路径和日期项

[IniLayer](../Vnpm/Proofs/IniLayer.lean) 证明路径查找的直接与递归分支，任意标记序列不改变所有位置的 JSON 投影或数组长度，命中对象的标记和嵌套分节会影响转换。日期展开时每个数组成员只作为一个值进入校验，输入替换后停用缓存。证明普通和可空数字的数组转换，以及经过日期视图后的条目与诊断来源。日期解析和数组重建的全语义等价仍由样本检查。

### P2.12g 严格枚举与日志

- [Validation](../Vnpm/Proofs/Validation.lean) 证明枚举接受值的形状、拒绝数组、通过校验时的成员资格及选择列表的字符串修剪。
- [Trace](../Vnpm/Proofs/Trace.lean) 证明日志等级的有效投影、单项数组的静默和详细输出规则。原 `failure_hidden` 的字符串前提无法排除数组形式的 verbose，现以前端实际读取的等级刻画可见性，并给出详细级别可见的充要条件。为使数组的 null 判断可归约，[Inspect](../Vnpm/Data/Inspect.lean) 按构造器判断。赋值记录只能来自指定布尔值或枚举，非限定赋值使标题整体隐藏。计时行位置与前后文拼接相符，空计时不改变原文本。

### P2.12h 数字与数组

[配置表](../Vnpm/Config/Schema.lean)使用显式键名列表，保留原 37 组及顺序。[Validation](../Vnpm/Proofs/Validation.lean)中的 kinds_count、kinds_unique 由内核计算 191 个键的总数与无重复性。mask_check 直接化简实际配置表、枚举和地址分支，涵盖成功与失败。number_text、nullable_number_text 说明两类文本转换的差别。
[Umask](../Vnpm/Proofs/Umask.lean) 的 validated_number 通过 Decimal.divide_exact 把取整关联到整数除以十的幂。validated_text 刻画文本结果。validated_again 涵盖解析值小于 2^53 的二次校验，区间外只沿用已有的二进制舍入证明。[IniLayer](../Vnpm/Proofs/IniLayer.lean) 证明保留至少一个实际成员时的重建结果、JSON 槽位和正负无穷成员。复核 19 条定理的依赖，含原有命令行和路径性质。

### P2.13a 环境中的数组

[Export](../Vnpm/Proofs/Export.lean)证明显式数组与标量默认值相异，允许导出的非环境来源数组在该条件下写入完整编码。命令行把值重置到默认时，以来源移除后的形状和成员为准。render_lookup 与 direct_lookup 关联进程变量、普通对象和直接赋值。原有不导出对象、排除键和环境来源的性质保持成立。[node_gyp_array](../Vnpm/Proofs/CommandColors.lean)证明 run 对实际读取到的路径数组采用数组渲染。复核 13 条定理，仅依赖标准逻辑基础。

### P7 / P11.13u 同版本替换

[InstallDiff](../Vnpm/Proofs/InstallDiff.lean) 的 change_iff 对两个均存在的节点刻画 decideEdit 产生 change 的充要条件，包括非根位置、版本、补丁、入口缺失和安装身份比较。missing_bin 及 different_archive 给出独立充分条件。前者只涉及已检测出的缺失集合，后者只处理已记录且被现有比较函数判为不等的元数据。二者均不证明文件系统观察或归档读取本身。五个小图从实际 Diff.calculate 验证动作、未改动、清理和叶子列表。核查 9 条定理的传递依赖。

### P3 包名、大小写表和上下文

`Vnpm.Proofs.Lower` 对生产二分查找证明命中条件和完备性，内核检查实际的两份表各行有效且相邻区间严格分离，推得任意在前区间的末端小于在后区间的起点。`following_iff` 对应跳过可忽略字符后的首项，`drop_converted` 按前缀中 İ 的个数补偿位移。结合 UTF-8 长度界，在实际 `JS.lower` 上证明任意位置的 Σ 由左右最近的有效上下文决定，İ 输出 i 与 U+0307。`Vnpm.Proofs.RegistrySpec` 证明四类包名警告的顺序、内置模块和大小写警告的位置，以及新包名有效性的充要条件。24 个定理逐项检查传递公理，均只用标准三项基础。表与 Node Unicode 语义的一致性由穷举差分提供证据，内核没有验证外部数据的来源。

### P2.13b 导入名与别名顺序

`Vnpm.Proofs.EnvironmentInput` 的 8 个新增定理涵盖拒绝前缀和接受名称的充要条件、任意混合大小写前缀后的截取、保留 `//` 及首个下划线、导出后再解析的值、末次非空值覆盖和同名键序不变。重新解析的结论是二次应用实际的键规范化逻辑。不同输入可能归并为同一键，未假定任意导出都能还原原名。逐项 `#print axioms` 均只含标准三项基础。

### P11.13v 依赖键

`Graph.Dependency.key_eq` 由结构的依赖字段给出。`eq_fields` 证明缓存没有在声明原有的五个字段之外引入可观察的相等性差异。对照按名重新小写的折叠，证明工作区与重复声明的装配结果，证明索引搜索、绑定、任意旧记录上的出边行和查询的首个命中或全部未命中。11 项新定理的传递公理均只含标准三项基础。本阶段的命题针对已有图索引的小写语义。

### P11.13w Unicode 分解与重排

[27 条定理](../Vnpm/Proofs/Nfkd.lean)在内核中检查两张区间表、展开码点范围及下标、相对等级和排序。韩文音节能从输出首音、中音与可选尾音重建偏移。对任意输入证明实际的归一化结果是逐字符分解的排列，每个连续组合段有序、同等级保序，遇到起始字符结束当前段，长度在原字符数和 18 倍之间。ASCII 快速分支和一般算法得到相同字符列表。公理检查中 2 项无需公理，其余只用标准三项基础的子集。表的 Unicode 含义由固定 Node 的穷举对照提供。

### P11.13x 依赖索引的等价关系与排列

[KeyCompatibility](../Vnpm/Proofs/KeyCompatibility.lean)先证明 Lean 小写相同的两个字符或相同或都属于 ASCII，再逐步证明分解、组合段排序、前后文与最终小写维持等价。内核核验 ASCII 的宽度界与上下文分类，混合字符串按任意长度归纳。旧的 `preserve_workspace` 无需新增前提；一般化的 `preserve_normalized_workspace` 也保护经完整归一化才相同的工作区。依赖表既证明新键唯一，也推得原小写键唯一。Map 输入的替换顺序和唯一性与优先级输入的工作区保护分别证明。

[Listing](../Vnpm/Proofs/Listing.lean)覆盖已安装和缺失项的排序输入、返回表的长度和范围、排名缺失时的失败与子列表排列。排序值与英文 ICU 规则的一致性由差分检查，仍信任外部运行时。构建、Lean 测试、证明清单和关键定理 34 项加关联 21 项的传递公理检查通过，仅见标准逻辑基础。

### P11.13y 选择器大小写与返回集合

[实际匹配函数](../Vnpm/Proofs/Selector.lean)对任意字符串（含空串）证明敏感和不敏感等号的充要条件。排序函数在直接排序和收到排名两条路径上均保持排列，行数错误时拒绝结果。缺失项采用统一的比较字符串。7 项传递公理检查、构建、单测、证明清单通过。Node 提供 ICU 比较值，未证明外部排序值本身。纯 `select` 不带排序服务时仍用内置比较器。

### P11.13z 节点替换

[Tree](../Vnpm/Proofs/Tree.lean)的 8 项检查覆盖没有前驱、父包未到、记录替换时点、保留条件、拒绝更早的子树项、保护稍后或其他目录的项、结果按下标精确对应及保持子序列。Lean 测试核查重新连接后的正反边、目录与声明缓存、相近路径、后到父包以及被替换的错误声明仍需报错。构建、测试、清单、8 项传递公理依赖核验通过。尚未证明整个可变索引构造与 Arborist 的等价性。

### P11.14e 工作区补链

[LinkedBuild](../Vnpm/Proofs/LinkedBuild.lean)对实际 `workspaceLink`、`occupied` 和 `fillSlots` 证明缺失目标不产生候选、初始占位的充要条件、输出保持子序列、输出键精确对应空闲候选键且不重复、首个候选保留、真实子项受保护。另核验原有精确位置与四种声明字段排除定理。9 项传递公理、构建、测试、证明清单均通过。

### P2.14a 父目录与遍历终止

[WinPath](../Vnpm/Proofs/WinPath.lean)证明父目录除相对终点 `.` 外是输入前缀，且保留识别出的根前缀。目录链首部为输入，末端为父目录不动点，逐步度量严格下降、无重复且长度有界。度量将 `.` 单列为 0，覆盖 `a` 到 `.` 的等长情况。9 条关键定理（含实现中的终止证明）的传递公理、构建、单测及清单通过。与外部 Node 词法规则的逐项等价仍靠差分验证。

### P2.14b 盘符目录和相对路径

[WinPath](../Vnpm/Proofs/WinPath.lean)证明无记录和有效记录的选择、保留相对路径的充要条件、同盘绝对回退、相对输出、无参数结果及父目录归约在任意基目录上的重放等价。原 `drive_root` 证明普通绝对目录辅助函数的行为，最终相对分支由 `relative_iff`、`drive_relative` 覆盖。14 项传递公理核验（含 7 项已有性质）、构建、测试和清单通过。

### 补全的切片和数组下标

`Vnpm/Proofs/Completion.lean` 的 `magnitude_exact` 展开十进制除法，`word_index_iff` 刻画可作为下标的非负整数。对实际 `cursor?`、`plan` 使用的 `sliceEnd` 和 `previousWord`，证明切片上界、负值非零时从尾部扣除、截断到零时为空、有效索引取最小值，以及前词对应原数组的下标、索引为空或零时缺省。9 项公理检查只出现标准三项。陈述起点为解析后的值，尚未证明全部 JS 字符串数值转换。

### 光标重叠与过滤

`Vnpm/Proofs/Completion.lean` 的 `firstMatch_spec` 与 `overlap_spec` 同时证明实际结果是词前缀、文本后缀，且长度不小于任一可行结果。`trailingHigh_iff` 刻画末单元的范围。普通字符串和半个代理对的候选分别以 `suggestions_full` 和 `suggestions_split` 刻画成员资格。`suggestions_subset` 给出保持顺序和重复次数上界的子序列。6 项检查只依赖标准逻辑。最长重叠的实现按长到短枚举文本后缀，最坏比较次数可为二次。

### UTF-16 截取与显示

[截取证明](../Vnpm/Proofs/Utf16Prefix.lean)直接从 `Char.valid`、`String.push` 以及 `Utf16.units` 展开，证明 `Utf16.length` 是编码后单元数，实际截取只将最后一个未配对的高代理项替换为 U+FFFD，结果长度是上限与原长的较小值。对完整前缀或有末尾高代理项的前缀分别证明原样保留或可还原。`Completion.projected_overlap` 把两种情况接到补全选出的最长重叠，结论在去引号之前成立。11 项公理检查只出现标准逻辑基础。

### 目录补全

`Vnpm/Proofs/Completion.lean` 新增 8 条性质，刻画 URL 排除、最后一段分割、同级条目前缀及子序列、清单名精确匹配、唯一候选的充要条件、全局名字筛选和顺序。公理检查仅出现标准三项。目录和链接可读性由运行时判断，读取失败按上游分别在父目录或单个同级条目处处理。

### 已安装树候选

[10 项证明](../Vnpm/Proofs/InstalledCompletion.lean)覆盖十进制深度比较和单调性、过滤根节点、候选对应实际树中的节点、深度不同时的优先顺序、全局与本地名字的成员资格、非空片段与数组冲突、混合结果长度和字符串去重。仅使用标准逻辑基础。没有证明英语排序与 ICU 完全等价，文件系统扫描和工作区发现仍在运行时边界。

### 自定义选项

`Vnpm/Proofs/Completion.lean` 中 7 项新检查刻画破坏标志模式的行终止符、键与别名的查找优先级、`--` 后让出控制、错误消息的两个分支和正常选项候选。`optionSource` 直接用于 `plan`，依赖只含标准逻辑。

### 视图补全

[字段证明](../Vnpm/Proofs/CompletionFields.lean)中 16 项覆盖私有键跳过、公开空值的失败传播、数组中空值与对象的不同路径、版本字符串所对应的全部连续序号及置换不变性、默认标签查找、不可比较版本、对象遍历的拼接性质和成功结果的双向分解。均通过标准公理检查。元数据来源、缓存和命令最终呈现由差分复核，未证明任意 JavaScript 对象的行为。

### POSIX 目录名

`Vnpm/Proofs/ConfigPrefix.lean` 的 `remove_component`、`trim_separators` 证明移除末段和任意尾斜杠，`dirname_component` 给出单斜杠根、双斜杠根与普通父目录的结果。`dirname_leaf`、`dirname_root`、`dirname_nonempty` 分别覆盖无目录的名字、全分隔符和任意路径。三个前缀来源定理保留原条件，把结果中的规范化父目录改为实际使用的 `Path.dirname`。9 项公理检查仅有标准三项。

### 用户代理替换

[Agent 证明](../Vnpm/Proofs/Agent.lean)定义无捕获匹配的归纳关系，证明 `expand` 的输出满足规格、任意推导均给出执行结果、输出唯一，及无美元串的原样展开。`consumed` 按原文片段计算下一处索引，`step_hit` 覆盖大小写保留的实际匹配，`replace_fold` 证明包括普通字符串快速路径在内的 `replace` 与逐段执行一致。9 项公理检查仅见标准逻辑基础。

### P2.15b 两种工作区请求

`Api.ConfigAgent.render_success_iff` 固定标记与宿主字段类型，任取两个 JSON 输入及输出，成功当且仅当两者都是字符串且返回 `Agent.render` 在对应变量和 CI 名称上的字符串结果。`render_legacy_eq` 在所有替换值不含美元时证明两条真实请求路径等价。JS 函数调用、类型转换及其可见顺序只做差分检查。

### P2.15c 服务器信息

`Config.CI.server_absent_iff` 对任意字符串刻画空后缀，涵盖解析失败和成功结果中没有主机两种情况。`no_authority` 排除普通路径内嵌的双斜杠。`server_hosted_iff` 给出 dotcom-hosted 与规范化主机、执行器的双向条件，`agent_github_hosted` 将其用于最终用户代理。依赖 `Url.option` 的实际输出，未证明该解析器与完整 WHATWG 规范等价。

### P2.15d CI 快速路径的充要条件

`Config.CI.vendor_table` 在内核中检查所有固定规则。多变量规则至少一项属于通用列表，等值规则要求非空通用值，子串规则与实际检查的路径一致且存在，所有名称非空。其余规则由 `simpleMarkers` 提取。`simple_hit`、`node_hit`、`matched_marker` 双向连接快捷条件与规则命中。`vendor_iff` 关联逆序扫描。`detect_iff` 对任意输入环境证明实际 `detect` 的充要条件。`defaults_vendor` 和 `Exec.vendor_disabled` 应用到真实配置与交互选择。供应商表提取由独立检查覆盖，未形式化 JS 源码求值。

### P11.14m 前缀表与最长匹配

[14 条 KMP 定理](../Vnpm/Proofs/Kmp.lean)从指定长度的前后缀出发。失配时任何仍可扩展的非空匹配都来自更短的前后缀，最长真前后缀是回退上界。`advance_from` 沿严格下降的链接归纳，`valid_build` 证明每一项确实对应最长真前后缀，`scan` 证明扫描始终保存最长匹配。`longest_spec` 与 `unique` 给出最大性和唯一性。[入口](../Vnpm/Proofs/Completion.lean)的 `overlap_eq_firstMatch` 证明包含两条快捷路径在内的真实函数等于原始扫描，原 `overlap_spec` 和 UTF-16 投影定理继续成立。

### P11.14n 真实折叠中的模式查询

`Kmp.Checks` 按 `advance` 的命中、停止和回退条件计一次模式查询。`Checks.bound` 证明查询次数加实际返回长度不超过旧长度加 2。`Pass` 对建表与扫描共用的折叠累加该不等式，`last_link` 将建表状态和实际返回值联系起来。`work_exists`、`work_unique` 排除不存在或任意指定的计数，`work_bound` 对两个真实折叠合计。`Completion.overlap_lookups` 代入实际截取和分支条件后得到上界，计数仅含模式查询，未计 UTF-16 转换、直接前缀比较、内存及运行时开销。

### P11.14p 名称与层次排序

`Completion.Deep.ranked_iff` 将结果对应到 `Archive.PackageOrder.applyReply` 验证后的条目和稳定的深度排序。`ranked_count`、`ranked_perm` 与 `ranked_names` 保证行数匹配和名称多重集不变。`ranked_depth` 证明浅层在前，`ranked_stable` 证明同深度保留先前顺序。序号是否符合 ICU 由所用 Node 决定，Lean 检查结构和范围，未证明 ICU 数据正确。

### P11.14q 排序与投影

`Collate.sortBy_perm`、`sortBy_ordered` 和 `sortBy_stable` 证明实际装饰、归并排序、去键过程的排列、有序与稳定性质。`original_weight` 通过可打印 ASCII 的有限核验和范围证明恢复每个字符，`recover_key` 与 `key_injective` 推广到任意长度。未主张完整 Unicode 排序等价。`Config.sortKeys_ordered` 及 `Completion.Deep.entries_ordered`、`entries_stable` 应用到配置键和安装树补全，后者同时考虑深度。

### P2.16a 配置变量展开

[Interpolation](../Vnpm/Proofs/Interpolation.lean) 的 `read_iff` 刻画非空名称、可选问号和右花括号。`Plan` 从原文描述最左匹配、失败后继续及最长连续反斜杠。证明扫描满足该关系，且任意合法分段必由扫描得到，故唯一。`Render` 以奇偶转义、成对保留反斜杠和缺失环境项直接规定最终串，替换值原样插入。`interpolate_iff` 对实际函数给出充要条件。[ApiConfigText](../Vnpm/Proofs/ApiConfigText.lean) 的 `syntax_render_iff` 延伸至字符串环境协议。JS 自定义属性读取和非字符串转换仍由差分核对。检查 22 条声明的传递依赖，仅用标准逻辑基础。

### P2.16b 文件取值

[ConfigWrites](../Vnpm/Proofs/ConfigWrites.lean) 的 `writes.ordered` 对任意写入序列给出按名称投影的等式。排序数字索引不会丢失两个动态路径的写入。对已解码文档，`DocumentInput.document_writes` 证明完整绑定列表在任意名称上的投影，包含反向存储和复合值标记。`ordinary` 给出普通键的查找等式，`text_iff` 在最后一个原始拼写对应字符串时连接渲染关系，`missing` 刻画无匹配时的返回。未声称验证 INI 的字节解码或磁盘读取。23 条声明的传递依赖仅含标准逻辑基础。

### P2.16c 环境输入

[EnvironmentWrites](../Vnpm/Proofs/EnvironmentWrites.lean) 证明没有起始符的字符串保持原样。结合环境字段唯一性与逐键写入证明，`EnvironmentInput.input` 对两条运行路径给出相同的绑定投影，涵盖列表拆分、动态路径和反向存储。`kept_iff` 以原始名称的互斥判断及渲染关系刻画入选条件，`scalar_missing_iff`、`text_iff` 分别刻画标量缺失及文本值。`declarations` 保留全部规范化名称。15 条声明仅依赖标准逻辑基础。进程启动与 JS 环境对象转换由对照覆盖。

### P11.14r 包编辑时的英文排序

[NameOrder](../Vnpm/Proofs/NameOrder.lean) 证明可打印名称的精确范围，外部表的长度、范围及名称覆盖，缺项拒绝、按权重有序、相等稳定和多重集不变。列表命令共用同一解码。[Update](../Vnpm/Proofs/Update.lean) 证明按修改后数据收集的名称覆盖每一组，成功写入必须完成所有编辑、字段校验和最终渲染。复核 20 条相关声明，仅使用标准逻辑基础。英语地区的 Unicode 权重由 Node ICU 提供，未形式化证明其算法。

### P11.14s 安装清单

[InstallSave](../Vnpm/Proofs/InstallSave.lean) 证明实名请求来源、缺失边判据、禁用保存与有边无目标的处理。另证明编辑范围内的名称收集、排序表覆盖充要条件、按组保留键值与权重顺序、写入路径和 CI 文件限制。[ApiArbReifySave](../Vnpm/Proofs/ApiArbReifySave.lean) 对两种报文均给出成功的充要条件。复核 14 条声明，仅使用标准逻辑基础。保留平台排序服务和文件系统为外部边界。

### P11.14t 递归键序与目录项

[LockOrder](../Vnpm/Proofs/LockOrder.lean) 证明可见字段键值的排列、优先级顺序和稳定性，及任意深度的 `checkedCanonical` 成功当且仅当所需名称齐全。缺项拒绝整份结果，无需权重时等同纯路径。英文权重内容来自本机 Node。[WorkspaceWalk](../Vnpm/Proofs/WorkspaceWalk.lean) 证明同级排序的排列和顺序、规范化首项、枚举结果来自已有目录项及纯通配符分支等性质。合计检查 24 条声明，仅依赖标准逻辑基础。

### P11.14u 求解拒绝次序

[Verify](../Vnpm/Proofs/Verify.lean) 证明出现拒绝当且仅当存在未豁免且未通过的请求，错误选取首个违规项。项目内部使用中的非捆绑 prod 声明和普通 prod 边在给定活动条件下不可豁免，若实际目标不满足该边则必有拒绝。[Ideal](../Vnpm/Proofs/Ideal.lean) 将此判据接至 finish，区分结构检查、包检查和最终校验，给出被拒请求的来源。复核 7 条声明，仅使用标准逻辑基础。未证明上游 JS 去重实现或文件系统行为。

### P11.14v Yarn 条目

[YarnOrder](../Vnpm/Proofs/YarnOrder.lean) 证明键排列、权重顺序与等权稳定性、字段优先级、校验单行及全部有效条目所需名称的充要条件。逐条渲染及文件排序成功时，条目数保持，每个有效输入都对应输出中的渲染结果。证明本地成功路径与纯渲染一致。21 条新增声明仅依赖标准逻辑基础。排序服务是否符合平台 ICU、树遍历是否收集全部所需键仍在证明范围外。

### P11.14w 名称索引

[StringKeys](../Vnpm/Proofs/StringKeys.lean) 将哈希集合与已访问的倒序键列表逐步对应，证明任意输入的 distinct 与 List.eraseDups 完全相等。另证追加单项的行为、名称集合、无重复及合法排序响应的覆盖范围。复核 6 条声明，只依赖标准逻辑基础。没有对哈希冲突分布或运行时间作假设。

### P11.14x 依赖重叠

[DependencyGroups](../Vnpm/Proofs/DependencyGroups.lean) 证明索引筛选等价于逐键查找，保留原有相对顺序。批量更新包含某一键值当且仅当该键同时属于原普通和 peer 声明且与新 peer 有效值相同。另证无重合时不重写、无关字段不变、写回后取值公式、键无重复与普通键首现顺序。复核 15 条声明，只依赖标准逻辑基础。

### P2.16d 生产环境的来源

[ProductionEnv](../Vnpm/Proofs/ProductionEnv.lean) 描述在任意已处理前缀上，单层未报错、声明触发键且有效省略 dev 的条件。证明对全部来源折叠与实际 flatten 的充要关系。配置导出的通用名称、显式字段和附加赋值均保留原 NODE_ENV。对使用该配置的脚本，production 的来源是某个已处理层启用、最终省略 dev 或初始值已为 production。无前两项时保留初始值，包括缺失。直接 Arborist 路径保留原环境。复核 17 条新声明，其中一条无公理依赖，其余仅依赖标准逻辑基础。命题前提将加载对象的配置绑定到真实 flatten 结果，未覆盖操作系统传递环境的实现。

### P2.16e 有序环境

`Config.Environment.ordered_table` 把哈希表读值化为反向更新列表接原始继承列表的首次查找。`ordered_spec`、`ordered_keys`、`ordered_nodup`、`ordered_lookup` 分别给出完整列表、键序列、唯一性和覆盖公式。即使输入关联表含重复继承键，也使用继承表的首个值。更新按出现顺序以后者为准。

`Lifecycle.Invocation.keys/unique/value/fixed` 覆盖实际 `withPaths`，包括 PATH 拼写以外的查值、包路径、事件、命令及默认 node-gyp。命令路径显式提供 node-gyp 时再经同一个合并器替换。已有 `Runtime.TreeScripts.event` 和 `Api.Hook.fixed_fields` 从该结论推导。新增 14 条，连同 4 条复核定理，公理依赖均限于标准基础。此处不证明系统调用与子进程保留顺序。

### P2.16f 递归投影与最终脚本环境

`PackageLeaf.emitted` 和 `flatten_leaf` 分别证明路径到赋值、赋值到路径。数组要求实际下标取值成功，标量包括 false/null 映空串和数值按 Decimal 输出。对象按关联列表的成员解释，重名路径都可能产生赋值。`package_member` 以 pkg.get? 选择五个入口，`package_separate` 证明所有生成键均与保留变量和 PATH 的任意大小写拼写分离。`last_package` 用列表后缀无同名键刻画最后一次赋值。

`Runtime.Script.processEnv` 从前台脚本启动代码中提取，`process_package`、`process_has_leaf` 把最终值连回对应叶子，`process_gyp` 处理显式和默认路径。`script_production` 在 P2.16d 上再覆盖任意额外环境，`Build.no_node_env`、`version_no_node_env` 排除这两个调用者额外覆盖。17 条新增定理已查公理依赖。边界止于交给 spawn 的关联表，未证明外部解释器保留变量或数值转换与所有 JS Number 表示相同。

### P2.16g 配置导出环境的键与值

`Environment.only_lookup` 从键唯一性与查值推出过滤结果仅一行。`Export.field_order/process_order/unique` 证明继承键和顺序赋值的首次位置保持到字符串对象，`process_value` 给出任意键的读值公式。`version_is_dynamic`、`launch_paths` 核对版本默认值与调用路径。命令层的 `command_order/command_unique/command_values` 覆盖加入命令字段后的实际结果，保留颜色、生产环境和显式 node-gyp 定理。10 条新增、8 条复查，均只有标准逻辑依赖。

### P2.16h 用户代理版本的可见性

`Config.Agent.sequential` 在任意优先级列表上证明从低到高的状态更新同时维护全局版本与最后一次回调捕获的版本，与生产路径从高到低的直接查找一致。`origin_iff` 给出两个分段条件，先定位最高优先级的三个触发键之一，再在该层及其原型中选择没有更高覆盖的版本。`defaults_only`、`cli_refresh`、`no_callback` 覆盖边界。`Lifecycle.command_agent` 把捕获值连到交给脚本的用户代理。9 条新增定理仅依赖标准基础，未把模板替换过程与 JS 引擎等价当作已证结论。

### P2.16i 重复赋值与 PATH 判断

[有序环境](../Vnpm/Proofs/OrderedEnv.lean)的 `distinct_unique`、`lookup_of_unique` 和 `read_all` 支持 `Config.Environment.ordered_existing`。若键唯一且该键已取相同的值，再赋值后整个有序列表保持不变。键唯一这个前提由实际调用中的 `Invocation.unique` 给出。[脚本启动](../Vnpm/Proofs/PackageEnv.lean)的 `Runtime.Script.process_spec` 据此证明，省去默认 node-gyp 路径的重复写入与原先按非空参数覆盖的定义相等。空路径和自定义路径都在结论内。

[调用环境](../Vnpm/Proofs/InvocationEnv.lean)的 `Lifecycle.path_key` 证明按字符数提前排除非四字符键，与直接小写后匹配 `path` 等价。这 6 条新定理和 `prepend_lookup`、`process_lookup`、`process_gyp` 均已检查传递公理。`read_all` 无公理依赖，其余只用标准逻辑基础。证明覆盖传给进程层的环境列表，操作系统实际交付的值与迭代顺序另用[大型脚本环境差分和基准](PERFORMANCE.md)核对。

### P5 与 P11 B5 · 安装时的元数据缓存

[安装解析器](../Vnpm/Runtime/Manifests.lean)在 `Session.registry` 的命中、新值写入和读取失败处分别调用 `Journal.touch`、`Journal.record` 和 `Journal.forget`。[淘汰计划](../Vnpm/Runtime/DocumentCache.lean)复用 [Arborist 工作区](../Vnpm/Api/ArbPackumentCache.lean)的权重函数。已知长度小于 10,000 字节的文档按两倍计，其余可缓存文档按长度的 1.5 倍向下取整。

[执行路径证明](../Vnpm/Proofs/DocumentCache.lean)包含以下结论。

- `admissible_iff` 给出单条准入的充要条件。长度须在 1 到 999,999 字节之间，权重不超过 V8 堆上限的八分之一。`fit_partition`、`fit_total`、`first_overflow` 和 `fits_all` 证明按新到旧的顺序保留能放下的最长前缀。遇到第一个放不下的条目时，后面更旧的条目也要淘汰。
- `record_key` 和 `record_other` 分别规定新键及其他键在实际哈希表中的查询结果。覆盖成不能缓存的值时，旧值也会被移除。`forget_key` 规定读取失败后键缺失，并返回原来是否存在。
- `Bounded` 同时要求表内的每份文档有对应权重记录，列表的每个键都有实际文档，键不重复，总权重至多为堆上限的四分之一。空状态满足它，命中、删除和写入保持它。`hit_newest` 证明命中的键会移到首位。
- `heapFlags_only` 限定[运行时元数据进程](../Vnpm/Runtime/Node.lean)额外接收的选项，只允许按自然数重新拼出的两种堆大小参数。没有转发 `NODE_OPTIONS` 原文，未建模所有 Node 选项和引号语法。

本批检查了 28 个定理（含私有辅助）的传递依赖，仅使用 Lean 标准逻辑基础。证明的上界只约束元数据表的估算权重。V8 返回值、响应长度、并发调度、其他缓存、堆实际占用和操作系统内存没有这个保证。[Lean 回归](../Tests/DocumentCache.lean)核对精确边界、替换和释放日志标志。[安装差分](../scripts/check_document_eviction.py)在回环服务中禁用 HTTP 缓存，按请求顺序和锁文件观察真实命中与淘汰。

### P5 Git 的 SSH 地址和传输

[地址选择证明](../Vnpm/Proofs/GitRemote.lean)对 [repositoryRoute](../Vnpm/Package/GitRemote.lean) 使用的实际解析器分别证明输入地址与传给 Git 的操作数相同、传输匹配、离线不选择远程仓库。SSH 成功选择蕴含来源显式请求 SSH 且没有内置托管映射，权限段通过校验，路径分量安全且字符受限。`ssh_environment` 证明 [传输](../Vnpm/Runtime/GitRemote.lean)使用的设置保留调用者的绝对代理路径和固定的命令。普通 URL 保留排除登录名的原约束。[子模块](../Vnpm/Proofs/GitModules.lean)还须保持传输和完整主机字段。

[库的传输与结果核对](../Vnpm/Proofs/ApiPackGitNetwork.lean)使用相同选择，并在返回时检查地址、提交与目录。托管回退仍仅使用 [已验证的 HTTPS 映射](../Vnpm/Proofs/ApiGitFallback.lean)。Lean 未证明操作系统的参数解析、Git、OpenSSH、代理的密钥操作或对主机的信任。[本地差分](../scripts/check_git_ssh.py)检验这些接口的组合行为。

### P8 远程 Git 的缓存安装

[ApiExecJob](../Vnpm/Proofs/ApiExecJob.lean) 的 `Git.selected` 证明确认记录必须对应缓存键中的请求和本次安装项，固定地址保留来源、完整提交和安装目录。`Git.authorized` 把实际查找所得与通过校验的记录联系起来，`Git.ideal_closed` 排除单独求解得到远程读取许可。`Git.checked_address` 约束清单地址和显式完整提交号。这些结论用于[执行入口](../Vnpm/Runtime/ApiExecJob.lean)为客户端选择已核对的来源。

清单与记录的对象身份、确认对话、进程间通信、Git 命令和实际写入都在这些定理之外。四种本机传输的[对照](../scripts/check_api_exec_git.py)同时检查传输和可执行文件，分支移动和显式子目录对应的结果分别断言。

[ExecGit](../Vnpm/Proofs/ExecGit.lean) 的 `pin_identity` 证明安装地址指向同一仓库、提交和按原请求选择的目录，`inspected_identity` 进一步连接命令行清单的公开地址和显式提交号。`selected_iff` 证明筛选记录与本次缺包和新增项之间的双向关系。`active_request` 将传输时的查找结果追溯到具体请求和清单，地址必须是原请求或记录中的固定地址。[安装入口](../Vnpm/Runtime/ExecInstall.lean)在用户确认后应用这两个函数。Git 返回的对象、运行时缓存内容和克隆操作仍需单独验证。

### P3 初始化模板的退出状态

[CustomInit](../Vnpm/Proofs/CustomInit.lean) 的 `final_status` 和 `final_success` 证明在命令状态为一个字节时，成功命令继承模板的退出码，失败命令保留自身状态。进程向系统报告低八位。`listener_success` 和 `listener_failure` 证明提前结束时，首个退出监听器只把零改为失败，保留有符号非零值。[控制通道](../Vnpm/Runtime/InitChannel.lean)和[会话](../Vnpm/Runtime/InitModule.lean)在处理退出消息、通知 Node 退出和等待子进程时使用这些函数。定理不假设其他监听器一定保留该值，最终进程状态仍取自系统。

[InitPolicy](../Vnpm/Proofs/InitPolicy.lean) 的工作区预检结论适用于任意初始化会话。输出和回调顺序、信号、退出监听器内的配置查询与模板修改退出码的行为通过[进程差分](../scripts/check_custom_init.py)复核。子进程调度、通信、回收以及 JavaScript 执行本身属于运行时边界。

### P8 执行库的本地 Git 对象

[ApiExecJob](../Vnpm/Proofs/ApiExecJob.lean) 的 `Git.inspected_commit` 证明本地和远程两条路径都保留已核对的提交。`Git.local_inspection` 证明本地来源必须有可用的绝对路径和两个空的网络参数，结果不携带 SSH 代理、证书或克隆选项。`Git.selected` 将提交保持结论用于命令请求、安装目录和提交之间的对应关系。文件系统读取与分支移动仍由[调用对照](../scripts/check_api_exec_git.py)验证。

### P2 / P5 来源配置与字段补全

[Completion](../Vnpm/Proofs/Completion.lean) 的 `offline_lookup` 和 `source_lookup` 证明补全只接收开启离线的覆盖值，五项来源与脚本配置只传给字段查询。[GitRemote](../Vnpm/Proofs/GitRemote.lean) 的 `default_shallow_iff` 把默认浅克隆标志与传输目标和主机表联系起来。实际克隆还取决于引用选择，Git 与网络行为靠请求记录核对。

[Download](../Vnpm/Proofs/Download.lean) 的 `public_integrity` 证明归档构造的版本记录保留下载地址，两个公开的摘要字段按报告标志同时给出本地测量值或同时为 `null`。缓存是否报告、测量值的计算和远程响应内容不在该证明范围内。

### P4 / P9 节点字段筛选

[共享筛选器](../Vnpm/Graph/Query/Filter.lean)把三个依赖类别和六个伪类编译为带类型的字段检查。[命令行求值](../Vnpm/Graph/Query/Evaluate.lean)先检查缺失对象和空值，再按谓词筛选。[Selector](../Vnpm/Proofs/Selector.lean) 中 `NodeFilter.selected` 给出成功筛选的成员充要条件。`deduped_target` 针对实际目标节点的入边数，`invalid_exists` 针对存在无效入边。`deduped_missing` 和 `prod_selector` 分别证明嵌套缺失对象读不到目标时的报错以及读取开发标志时的保留行为。

[ApiArbQueryPlan](../Vnpm/Proofs/ApiArbQueryPlan.lean) 中 `field_unique` 证明两个字段检查的编码相同当且仅当检查本身相同，涵盖字段路径、运算和参数。定理止于 Lean 的 JSON 值。属性读取及其副作用、可变对象、迭代器与比较运算的 JavaScript 语义由[对象对照](../scripts/js/arb-query-fields.cjs)检查。

### P6 / P7 替换后的必需依赖与延迟清理

[Mutation](../Vnpm/Resolver/Mutation.lean) 在重新连接依赖图后选出删除候选。[Place](../Vnpm/Proofs/Place.lean) 中 `displaced_survives` 证明存在来自其他位置的无效必需入边时，本次删除集合不含替换位置。`deferred_iff` 证明延迟标志还要求该位置确实在原删除集合内。`other_candidates` 证明其他位置的候选资格不变。

[Ideal](../Vnpm/Resolver/Ideal.lean) 让不再满足的使用方重新入队，待重新计算依赖标记再清理。[deferred_prune](../Vnpm/Proofs/Ideal.lean) 证明局部清理的直接候选必须同时有父节点、标记为多余且属于待清理范围。这个结论不涵盖文件系统、子树移动或求解完备性。最后仍须通过 [Verify.check](../Vnpm/Resolver/Verify.lean)。

### P6 peer 冲突的请求来源

[候选分组](../Vnpm/Proofs/Ideal.lean)区分从项目中找到的满足节点和虚拟组，前者不能作为虚拟组复用，后者保留原组。重新检查了共享初始组与逐请求构建的等式。[报告排序](../Vnpm/Proofs/PeerReport.lean)证明重新登记保留全部入边及重数，后接入的请求方按其登记位置排在后段。结合[深度约束](../Vnpm/Proofs/PeerFailure.lean)，既有宽度界仍涵盖排序后的全部可见边。

[实际解释](../Vnpm/Graph/PeerReport.lean)将项目的入边顺序传入[节点解释](../Vnpm/Graph/Explain.lean)，在同次冲突中共享已完成的节点。[缓存命中和循环回边](../Vnpm/Proofs/Explain.lean)的性质仍对任意入边选择成立。还证明了嵌套旧节点的默认警告只呈现标题。未证明任意换位历史与上游的事件顺序或完整文本等价。

### P6 / P7 复用旧包与可选下载失败

[目标图检查](../Vnpm/Proofs/Ideal.lean)证明补查候选必须尚未访问、在跟随范围内，并且有一条已报告问题、未豁免为 peer 冲突且满足求解条件的出边。普通放置和待处理的链接有优先权，没有载入旧树或未发生修改时，不会引入新工作。可达性筛选和步数上限仍以实际代码为准，未证明全局收敛性。

[下载检查](../Vnpm/Proofs/Unpack.lean)证明可选失败不进入必需包的延迟错误集合。必需包仅在合并下载时暂存指定 HTTP 状态或目标版本选择错误。[执行层](../Vnpm/Runtime/InstallTree.lean)还须检查[可选依赖闭包](../Vnpm/Install/Retention.lean)内所有节点才能丢弃分支。这些性质不保证任意并发请求的完成顺序。

### P6 / P7 清理后的可选 peer

[清理证明](../Vnpm/Proofs/Ideal.lean)的 `Prune.previous_iff` 刻画[实际判断](../Vnpm/Resolver/Ideal.lean)选中原副本的全部条件。删除后必须有不兼容的目标，旧边和新边的声明相同，旧目标已被移除、无读取错误且重新验证满足原声明。明确记录的 peer 冲突不参与恢复。

`remaining_iff` 和 `keeps_providers` 证明依赖遍历成功后，本次恢复的起点均从待删除列表排除，起点原在列表中时长度严格减少。递归只在长度严格减少时继续。仍由 `Verify.check` 检查最终依赖图，保留与首装相同的依赖标记和豁免范围。未证明所有可选 peer 都能成功放置，也未证明保留集合最小。

### P6 变更声明前的求解队列

[请求](../Vnpm/Resolver/Requests.lean)在增加、移除或强制替换声明时保留原树用于初始扫描。[求解入口](../Vnpm/Runtime/Resolve.lean)将原树和编辑后的树分别交给[目标图](../Vnpm/Resolver/Ideal.lean)。[开关证明](../Vnpm/Proofs/Requests.lean)刻画省略原树的条件。[队列证明](../Vnpm/Proofs/Ideal.lean)的 `initial_pending_from` 证明初始成员的充要条件。普通重试的可达性与问题边均来自原树，节点是否还在目录中、显式请求与更新对象由当前树决定。该性质不约束后续放置策略和进程执行。

### P2 / P9 动态配置对象的读写

[配置选择](../Vnpm/Api/ConfigSelection.lean)给出 17 个选项的操作次序。[检查](../Vnpm/Proofs/ApiConfigSelection.lean)证明名称不重复，按名称取得的序列等于相应规则逐项编码的结果。直接赋值、转交其他定义和显式复制的字段受 `mayWrite` 约束。只有 `save-bundle` 为假值的分支能把未转换的条件值直接写回。

[适配层](../workspaces/config-selection.cjs)按表访问调用方对象，并执行 JS 的真假转换和严格比较。证明不限制外部 getter、setter、动态键名复制或回调的副作用。[动态输入差分](../scripts/js/config-selection-live.cjs)另行核对调用顺序、对象身份和异常前已经产生的效果。
