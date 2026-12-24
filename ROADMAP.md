# vnpm · Formal Verified NPM

用 Lean 4 实现 npm 与 npx，逐步覆盖 npm CLI、工作区库承担的包管理行为以及跨平台交付。以可执行规格、内核检查的证明和保留原断言的兼容测试共同验收。

**参考基线**　`~/projects/npm-src` 的 `npm@12.2.3`，提交 `7acc37758c66bd6c7fb04d80e21b61c2e886a71a`。详见[源码与测试地图](docs/UPSTREAM.md)和[开发约定](AGENTS.md)。上游更新时单独评审命令、选项、依赖、测试和快照的变化，保留旧基线的回归用例。

## 怎么衡量完成度

- **行为兼容**按命令、子命令、选项、平台和场景跟踪。比较退出码、信号、stdout、stderr、文件树、锁文件、网络请求与脚本事件。命令名可解析只记为分派进度。
- **形式化验证**按性质跟踪。每项登记规格、实现、定理、前提、依赖公理和未覆盖的边界。证明必须约束实际使用的定义。有限样本通过不能推出对所有输入等价。
- **交付范围**包括 npm、npx、启动器、帮助与文档、Arborist 以及十个 `libnpm*` 库和配置库的相关语义。另行核对 Arborist 诊断 CLI 和各库对外接口。上游已移除的根 JS API 保留其错误行为。注册表服务端、Node 运行时和待执行的用户脚本属于外部环境。
- **最终门槛**为下表全部命令及跨命令流程都有可追溯证据，适用原测逐条对照，差异逐项解决，平台矩阵通过，关键性质与信任边界可审计。原版 npm 只作为参考，发行程序不得透传给它执行。

各外部接口由[原生边界检查](docs/NATIVE.md)对照本版 Lean 编译器生成的实际调用签名。

## 架构与验证边界

| 层 | 放置内容 | 验证方式 |
| --- | --- | --- |
| `Vnpm/CLI`、`Vnpm/Config` | 选项与命令解析、配置来源、工作区选择、输出与退出决策 | 名称解析、优先级、错误分类的定理和 CLI 差分 |
| `Vnpm/Package`、`Vnpm/SemVer`、`Vnpm/Lockfile` | 包描述、依赖规格、版本范围、锁文件解码与规范化 | 往返性质、选择的健全性和格式回归 |
| `Vnpm/Graph`、`Vnpm/Resolver`、`Vnpm/Install` | 有限图、约束、放置、变更计划、执行状态机 | 图不变量、成功与失败条件、计划执行的前后置条件 |
| `Vnpm/Registry`、`Vnpm/Commands`、`Vnpm/Runtime` | 协议、命令编排和文件系统、时钟、进程、网络边界 | 纯计划与效果轨迹对照、隔离集成测试、故障注入 |
| `Vnpm/Proofs`、`Tests`、`scripts`、`docs` | 实现上的定理、回归、基线差分、证据索引 | 纳入默认构建和可复现检查，按需创建模块 |

核心先接收显式输入和环境快照，返回结果、结构化错误或待执行动作。I/O 层执行动作并把观察结果送回状态机。以有限节点 ID 和独立的目录、依赖、链接关系描述图。循环依赖需要显式访问集和终止论证。耗尽资源必须报告，不能伪装成无解。

证明覆盖模型内的性质。系统调用、文件系统并发、外部进程、网络、编译运行时及第三方完整性校验库的假设分别记录。若先写朴素规格再优化，需证明优化实现与规格的关系，并让 CLI 使用被验证的路径。

## 分阶段交付

按依赖顺序推进。每阶段可按一个可观察行为拆成小提交，表中性质是计划目标。跨阶段功能先在明确子集内验收，依赖齐备后再关闭整条命令。

| 阶段 | 实现边界与主要上游入口 | 验收用例和证明目标 |
| --- | --- | --- |
| P0 基线 | 固定工具链、源码提交、Lake 库、可执行文件、测试驱动与只读差分入口 | 干净环境能构建和复验，原仓库保持不变，缺基线时差分检查失败 |
| P1 命令行 | `bin/`、`lib/cli/`、`lib/npm.js`、`cmd-list.js`、`base-cmd.js`。先识别名称和版本开关，再做 argv、帮助、嵌套命令、显示及退出 | 对照 `test/bin/`、`test/lib/{cli,npm.js,load-all-commands.js}`。证明解析结果属于目录、精确拼写优先、歧义不会随意选中 |
| P2 配置与工作区 | `workspaces/config`、`get-workspaces.js`、`config.js`。保留来源、类型、显式与隐式选择、全局模式、环境导出和敏感值脱敏 | 覆盖七层来源冲突、非法位置、缺失文件、workspace 拒绝路径。证明有效值由最高优先级的有效来源决定 |
| P3 包与版本 | `package.json`、package spec、SemVer 与范围、tag、alias、目录、tarball、Git、URL、`libnpmversion`。先纯解析，延后有副作用的步骤 | 用固定版本的依赖库作参考。证明规范化幂等、排序性质及选择的版本满足适用约束。覆盖预发布、非法输入和保留未知字段 |
| P4 锁文件与已安装图 | Arborist `node/edge/link/inventory/shrinkwrap`、`load-actual`、`load-virtual`。处理 v1 到 v4、隐藏锁、忽略根 shrinkwrap 的规则、链接、重复版本与环 | 重放 `test/arborist/load-*.js`、`test/shrinkwrap.js` 和图查询 fixtures。证明规范化往返及已解析边的目标存在，显式保留缺失边 |
| P5 注册表和缓存 | 读取元数据、候选筛选、离线缓存、下载和校验。先离线与模拟注册表，再做认证、代理、重试、镜像和外部来源 | 对照 `mock-registry`、`libnpmsearch`、`libnpmdiff`。证明离线计划不发网络请求，校验失败的内容不能进入可安装状态 |
| P6 目标图 | `build-ideal-tree`、`can-place-dep`、`place-dep`、overrides、peer、optional、平台、去重、工作区与安装策略 | 从本地小图到 Arborist 冲突语料。比较实际位置、被忽略边和 ERESOLVE。证明终止及成功结果满足当前模式下的强制约束，明确失败类型 |
| P7 安装与清理 | `install.js`、`ci.js`、`validate-lockfile.js`、`diff`、`reify`。先只输出计划，再在临时目录执行，加入补丁、扩展、链接、回滚和重建 | 从无脚本本地包开始。证明 ci 校验失败不产生清理动作，ci 不保存清单及锁，限定条件下执行计划可达目标。对照安装树、错误和重复执行 |
| P8 脚本与 npx | `lifecycle-cmd.js`、`run.js`、`exec.js`、`libnpmexec`、`npx-cli.js`、`install-scripts.js`。补全 P3/P7 的脚本交互、bin、PATH、信号、脚本授权和扩展执行 | 在受控脚本上比较事件顺序、参数和退出码。证明被策略拒绝的脚本不出现在执行计划中，区分显式 run 和安装钩子 |
| P9 制品与发布 | `libnpmpack`、`libnpmpublish`、`stage/`、标签与弃用。处理文件选择、tarball、发布参数、工作区、dry-run 和来源信息 | 在模拟端点核对清单、包内容与请求。证明 dry-run 不产生远端发布动作、制品路径满足约束 |
| P10 账户、组织与审计 | `libnpmaccess/org/team` 对应三个库、`trust/`、身份、令牌、OIDC、审计和修复流程 | 模拟多因素认证、缺权限、凭据作用域与审计修复。检查重定向和日志，证明模型内凭据发送受到目标作用域限制 |
| P11 交付与兼容回归 | 补齐工具命令、帮助、补全、shell/cmd/PowerShell、全局布局、跨平台交付、工作区接口与诊断 CLI | 核对全部命令与选项矩阵，跑根和各包原测、双实现回归、源码与打包冒烟。记录冷启动、大图时间和峰值内存，复审全部证明依赖 |

### 顶层命令归属

每个正式名称在表中只出现一次。阶段表示主要实现时间，验收可以跨阶段。P6 为多个命令共用的依赖解析器。另跟踪 56 个显式别名、唯一前缀、子命令以及 npx。

| 阶段 | 数量 | 命令 |
| --- | ---: | --- |
| P1 | 3 | `help` `help-search` `completion` |
| P2 | 5 | `config` `get` `set` `prefix` `root` |
| P3 | 3 | `pkg` `init` `version` |
| P4 | 6 | `ls` `ll` `explain` `query` `fund` `sbom` |
| P5 | 7 | `ping` `view` `search` `outdated` `diff` `cache` `doctor` |
| P7 | 10 | `install` `ci` `update` `uninstall` `dedupe` `find-dupes` `prune` `link` `rebuild` `patch` |
| P8 | 13 | `run` `test` `start` `stop` `restart` `exec` `install-test` `install-ci-test` `install-scripts` `approve-scripts` `deny-scripts` `explore` `edit` |
| P9 | 7 | `pack` `publish` `unpublish` `stage` `dist-tag` `deprecate` `undeprecate` |
| P10 | 11 | `login` `logout` `whoami` `token` `profile` `access` `org` `owner` `team` `trust` `audit` |
| P11 | 3 | `bugs` `docs` `repo` |

## 迭代检查单

1. 选定最小行为，列出上游文件和具名测试，固定输入、预期副作用和失败例。先复现差异。
2. 写出规格和实现，给出可审查的定理。无法证明的范围在此处登记，不得缩小原断言。
3. 运行构建、Lean 测试和针对固定提交的差分。对 JS 内部 mock 保留原测并新增对应的 Lean 测试。报告各自实际运行范围。
4. 记录通过、失败、未覆盖和环境阻塞。新增差异必须有回归用例。阶段收尾复查受影响的上游包及其依赖方。
5. 每次提交围绕一个可复验目的，保持文档中的进度、证据和实际代码同步。

## 当前进度

- [x] 盘点参考提交、执行路径、workspace、测试入口与命令归属。
- [x] P0 建立可复现的构建、测试及只读差分流程，见 [README](README.md)。
- [x] P1 首步完成顶层名称解析和单独的 `-v`、`--version`。
- [x] P1 解析 argv 的选项、短写、取值边界、位置参数与提前退出。配置域校验和错误输出继续在 P2 完善。
- [x] P2 首步接入配置来源与本地/全局 `prefix`、`root`，验证 cwd、父目录、环境和 `--prefix` 的影响。
- [x] P1 无命令和 `help` 概览、68 个命令与 11 个子命令的快速帮助、子命令用法错误。
- [x] P1 常见未知命令、脚本和可执行文件建议。
- [x] P1 Markdown 帮助搜索、上下文和排序。
- [x] P1 手册页查找与常见查看器路径。
- [x] P1 补全协议、静态候选、配置、脚本与手册补全。
- [x] P2 从子包探测 workspace 根并选择项目配置。
- [x] P2 配置默认值、读取、列表以及受保护键的输出约束。
- [x] P2 配置写入与删除的常用路径。
- [x] P2 不合规认证键诊断和 `config fix`。
- [x] P2 `config edit` 模板及编辑器调用。
- [x] P2 常见配置域、互斥项和依赖类型筛选。
- [x] P2 显式工作区选择器，对照上游工具函数。
- [x] P2 在 `pkg get` 中接入显式和隐式工作区选择。
- [x] P2 加载配置时生成子进程环境。
- [x] P2.1 复核配置数字的二进制舍入、十进制输出和极端指数。
- [x] P2.2 复核 before 的英文月份、旧式时钟、时区与时间上限。
- [x] P2.3 复核配置 URL 的地址、路径、国际化域名和写回。
- [x] P2.4a 统一 npmrc 的键顺序、引号、数组提升和嵌套分节读写。
- [x] P2.4b 处理数组下标分节、空位、长度与转义名称的声明顺序。
- [x] P2.4c 保留配置数组和对象的类型，核对读取、校验、写入和子进程环境。
- [x] P2.5a 归一化 scope 时保持所选来源和原始文件快照。
- [x] P2.5b 按扁平化顺序确定可写来源，区分显式 undefined、空值和缺失。
- [x] P2.6a 解析默认前缀与暂存路径，对照两种平台参数下的来源选择。
- [x] P2.6b 接入 Windows 配置目录、UNC 根与全局模块目录的词法解析。
- [x] P2.6c 区分两路终端、CI 默认值、编辑器返回和模板中的原始定义。
- [x] P2.6d 将本地命令、脚本 COLOR 与差异输出接到对应的终端。
- [x] P2.6e 查询、安装预览及日志的终端颜色。
- [x] P2.6f 进度帧计时、写入和暂停。
- [x] P2.6g 真实终端的定时刷新与前台交接。
- [x] P2.6h 查看器、帮助与前台命令的进度和失败输出。
- [x] P2.7a 依赖选择的类型转换与错误顺序。
- [x] P2.7b 继承数组与脚本的生产环境。
- [x] P2.8a 工作区声明重纳入、锁文件键匹配和同名覆盖。
- [x] P2.8b 目录扫描、隐藏名字、声明前缀优先级和重复诊断。
- [x] P2.8c 工作区英文排序与同名诊断中路径的优先级。
- [x] P2.8d 显式 workspace 选择、项目内外路径和筛选后的包写入。
- [x] P2.8e 工作区声明错误、清单归一化与配置加载退出状态。
- [x] P2.8f 按原始类型匹配工作区名称和合并 pkg 的 JSON 输出。
- [x] P2.8g 工作区目录链接与双星的有限遍历。
- [ ] P2 继续其余配置类型与平台差异。
- [x] P3 清单路径查询、设置和删除的纯函数。
- [x] P3 `pkg get` 常见文本、JSON 和清单错误。
- [x] P3 `pkg set`、`pkg delete` 与工作区逐文件保存。
- [x] P3 SemVer 完整版本解析、清理、优先级比较和构建元数据比较。
- [x] P3 SemVer 版本递增与预发布计数。
- [x] P3 常用 SemVer 范围、预发布筛选和最小/最大满足项。
- [x] P3 名称、注册表版本、范围、标签和精确版本的包 URL。
- [x] P3 解析别名、本地目录、压缩包、Git 和远程 URL。
- [x] P3/P4 共享同步和文件清单规范化步骤。
- [x] P3 `pkg fix` 常用修复步骤和告警。
- [x] P3 非交互 `init -y` 和 `init --force`。
- [x] P3 默认模板的逐行交互、校验和确认写入。
- [x] P3 关闭依赖树同步时的工作区初始化和严格策略冲突预检。
- [x] P3/P8 `init <spec>` 的初始化器名称、参数转换与无效请求。
- [x] P4 根锁文件的来源、版本、格式、常见冲突与错误。
- [x] P4 旧版依赖表转换和位置查找。
- [x] P4 隐藏锁时效、作用域目录、链接与缺失包检查。
- [x] P4 原始锁数据写回、排序和升级条件。
- [x] P4 依赖声明、优先级和工作区边。
- [x] P4 依赖匹配、备用规格与边错误。
- [x] P4 有限图、父级查找与已解析边存在性。
- [x] P4 依赖标志传播与共享子图。
- [x] P4/P6 普通根覆盖和规格引用。
- [x] P4 虚拟树、工作区链接与锁标志恢复。
- [x] P4 实际树基础扫描和锁元数据合并。
- [x] P4 隐藏锁快速路径与强制扫描。
- [x] P4 中间祖先目录补查。
- [x] P4 `ls`、`ll` 列表与过滤。
- [x] P4 `fund` 本地信息与打开网址。
- [x] P4 `explain` / `why` 已安装依赖反查。
- [x] P4 本地选择器解析和求值。
- [x] P4 `query` 本地查询输出与预期结果数。
- [x] P4 `sbom` 两种格式和依赖错误。
- [x] P5 注册表候选、平台和引擎要求。
- [x] P5 二进制内容 SSRI 校验和匹配证明。
- [x] P5 cacache 索引、内容寻址与互读。
- [x] P5 cache ls 和 cache npx ls/info。
- [x] P5 cache clean、verify 和 npx rm。
- [x] P5 GET 调度与 ping，记录离线差异。
- [x] P5 HTTP 响应缓存与重验证。
- [x] P5 注册表与本地目录 view、字段和工作区。
- [x] P5 search 请求、筛选与显示。
- [x] P5 outdated、工作区与发布时间限制。
- [x] P5 注册表清单和 fund 的注册表回退。
- [x] P5 query 的 `:outdated` 版本查询。
- [x] P5 内存 tar 解析和 gzip 读取。
- [x] P5 归档下载与校验、缓存互读和 cache add。
- [x] P5 作用域令牌与 Basic 认证、GET 重定向。
- [x] P5 HTTP 代理选择、CA 文件与双向 TLS。
- [x] P5 diff 行编辑和补丁格式。
- [x] P5 diff 归档文件过滤和解码。
- [x] P5 / P9 目录文件清单、忽略规则和补丁排除。
- [x] P4 / P8 实际树扫描的项目扩展发现与冲突。
- [x] P5 / P9 目录 tar 写入、回读证明及 gzip 对照。
- [x] P5 diff 的本地、已安装、工作区和注册表比较。
- [x] P5 doctor 分组检查、权限检查与缓存修复。
- [x] P5 / P9 捆绑依赖和链接目标检查。
- [x] P5 本地 Git 来源、版本和内容比较。
- [x] P5 显式 Git、HTTP 与 HTTPS 仓库的无凭据读取、安装和打包。
- [x] P5 嵌套 Git 子模块的固定提交、来源边界与归档。
- [x] P5 / P8 Git 准备、脚本授权、嵌套安装和循环限制。
- [x] P5 无准备脚本的 Git 捆绑依赖和目录型 bin。
- [x] P5 五种公开托管 Git 的身份、引用与固定提交归档。
- [x] P5 Git 引用别名、同名标签和版本范围。
- [x] P5 Git 检出时的 text、crlf 和 eol 属性。
- [x] P5 Git ident 标记与字节容量。
- [x] P5 区分 Git 布尔属性和同名字符串，按原路径读取实际生效的规则。
- [x] P5 Git UTF-16 与 UTF-32 工作树编码及组合转换。
- [x] P5 Git Latin‑1、Latin‑9、Windows‑1252 与 UCS 检出。
- [x] P5 / P9 包内文件模式的花括号范围与嵌套选项。
- [x] P5 / P9 `files` 相对路径、目录和递归通配符。
- [x] P5 / P9 包清单和忽略规则的扩展通配符。
- [x] P5 / P9 复核多语言文件名的归档顺序和清单顺序。
- [ ] P5 私有 Git、SSH 和复杂检出语义。
- [x] P6 依赖集合、替换、去重和 CanPlaceDep 判断。
- [x] P6 PlaceDep 放置、替换、冲突和待重算集合。
- [x] P6 版本和父级限定的覆盖规则、传递与冲突检测。
- [x] P6 可选分支、平台检查及目标图校验器。
- [x] P6 清单输入、候选 peer 集合、目标图队列和校验器集成。
- [x] P6 用户增删和更新请求、依赖类型和版本保存范围。
- [x] P6 起始树、旧锁补取和工作区选择。
- [x] P6 清单读取、预取和策略检查。
- [x] P6 根清单声明式 packageExtensions、作用范围和失效重算。
- [x] P6 补丁选择、读取、摘要和孤立条目处理。
- [x] P6 Yarn v1 解析、目标请求固定和摘要检查。
- [x] P6 全局请求。
- [x] P7 ci 前置校验与清理授权。
- [x] P7 安装差异计划与输出。
- [x] P7 本地安装与清理命令的无脚本预演。
- [x] P7 从目标树重建普通锁、隐藏锁和 Yarn v1。
- [x] P7 文件替换与失败回滚原语。
- [x] P7 --package-lock-only 写清单、根锁、隐藏锁与已有的 Yarn 辅助锁。
- [x] P7 本地链接、工作区、清理与重复安装。
- [x] P7 本地归档与 --install-links 目录解包。
- [x] P7 POSIX 本地可执行链接、无脚本 rebuild 与捆绑包筛选。
- [x] P7 嵌套更新保留未变子包，可选分支取包失败。
- [x] P7 从注册表和远程 URL 安装、镜像改写和来源限制。
- [x] P7 依赖补丁应用、失败处理与锁记录。
- [x] P7 patch ls、patch rm 与安装同步。
- [x] P7 patch add、commit、编辑目录和重放检查。
- [x] P7 patch update 三方合并和冲突后登记。
- [x] P7 POSIX 全局安装、更新、卸载和无脚本重建。
- [x] P7 link 注册及引入全局包和工作区。
- [x] P7 linked 布局投影与存储键。
- [x] P7 linked 差异、安装、隐藏锁和过期目录清理。
- [x] P7 从归档接入捆绑子包、重算差异与重建 bin。
- [x] P7 验证物理安装计划的目标状态（互不重叠的替换单元）。
- [x] P3/P7 version 与模板 init 默认工作区同步。
- [x] P8 run、test、start、stop、restart 与脚本列表。
- [x] P2/P8 devEngines 约束与命令前检查。
- [x] P8 POSIX 退出信号与转发。
- [x] P8 安装脚本来源与授权匹配、install-scripts、approve-scripts、deny-scripts。
- [x] P7/P8 rebuild 的依赖与链接脚本、严格审核、前台和后台执行。
- [x] P7/P8 常规安装、更新、ci、去重、清理、移除及全局安装的依赖脚本与严格审核。
- [x] P4/P7/P8 linked 存储的脚本、工作区逻辑链接与不变链接重建。
- [x] P7/P8 npm link 参与的脚本审核、授权与失败处理。
- [x] P7/P8 隐式工作区更新和 patch 的严格审核、元数据恢复。
- [x] P5/P7/P8 安装与 diff 所用的目录归档、prepare 环境和来源授权。
- [x] P8 项目根生命周期、install-test、install-ci-test。
- [x] P8 explore、edit、交互退出与浅层安装包补全。
- [x] P8 npx 参数改写、exec 的 bin 选择与命令编码。
- [x] P8 exec、vnpx 本地入口、缓存与命令执行。
- [x] P8 exec 的注册表与归档来源、终端交互、缓存竞争和跨实现复用。
- [x] P3/P8 init 与 create 的本地及模拟注册表初始化器和工作区登记。
- [x] P4/P8 实际树中的项目扩展变换、字段校验与依赖解释。
- [x] P6/P8 安装解析中的项目扩展执行、锁摘要与过期处理。
- [x] P9 归档清单、摘要、路径分量和日志格式。
- [x] P9 本地 pack 命令、工作区、生命周期、捆绑覆盖冲突和目的目录。
- [x] P9 pack 注册表来源、镜像、别名发布时间、只读本地 Git 与跨实现回读。远程 Git 见 P5。
- [x] P9 注册表写请求、预演、来源限制和重定向。
- [x] P9 deprecate 与 undeprecate、预演和版本范围。
- [x] P9 dist-tag、工作区列表及标签更新。
- [x] P8 / P9 CI 厂商识别、HTTP 与脚本 user-agent。
- [x] P9 CI 令牌交换与逐包凭据隔离，来源证明随发布另测。
- [x] P9 publish 与 stage publish 的注册表清单、附件和写请求构造。
- [x] P9 发布前的目录清单、自动修正诊断和元数据文件读取。
- [x] P9 publish 与 stage publish 的版本策略、授权、发布配置和本地目录提交。
- [x] P9 发布脚本、工作区和归档来源、最终附件检查。
- [x] P9 来源声明、摘要与包名约束、附件数据。
- [x] P9 Sigstore 接口和固定信任根的离线互操作。
- [x] P9 发布命令来源配置、签名和验签调用，真实在线服务未验证。
- [x] P9 unpublish 的版本校验、分发标签和修订号删除。
- [x] P9 stage 的查询、批准与拒绝。
- [x] P9 stage download 和完整暂存包流程。
- [x] P10.1 `whoami` 本地身份、注册表查询和多账户缓存隔离。
- [x] P10.2 `logout` 文件归属、定向撤销、作用域清理与失败保护。
- [x] P10.3 `org`、`team` 组织角色、团队及成员操作。
- [x] P10.4 `access` 可见性、读写授权、协作者和包发布多因素认证策略。
- [x] P10.5 `owner` 维护者变更和 `unpublish`、`owner` 的账户补全。
- [x] P10.6 `trust` 可信发布的创建、查询、撤销和确认。
- [x] P10.7 交互式一次性密码、受控重试和终端状态恢复。
- [x] P10.8 `login` 网页和传统登录、作用域持久化。
- [x] P10.9 网页二次认证、受信路径和授权重试。
- [x] P10.10 `token` 分页、令牌 ID、批量撤销、创建权限和账户切换。
- [x] P10.11 `profile get/set` 资料显示、变更与密码确认。
- [x] P10.12 二次认证终端二维码。
- [x] P10.13 `profile` 二次认证设置、登录方式迁移和恢复码。
- [x] P10.14 审计元数据、严重性、退出码和报告格式。
- [x] P10.15 `audit` 依赖筛选、压缩请求、错误处理和空报告。
- [x] P10.16 公告版本判定、间接依赖约束和范围压缩。
- [x] P10.17 `audit` 公告关联、注册表查询与修复建议。
- [x] P10.18 安装阶段的自动审计和结果汇总。
- [x] P10.19 `audit fix` 常规更新、受限的强制升级、预演与重新审计。
- [x] P10.20 `query :vuln`、审计子命令补全和请求保护。
- [x] P10.21 签名审计的安装清单、验证状态和报告纯函数。
- [x] P10.22 元数据身份绑定、密钥期限与注册表签名验签。
- [x] P10.23 `audit signatures`、来源证明与 TUF 信任更新。
- [x] P11.1 `bugs`、`docs`、`repo` 与多目标浏览器行为。
- [x] P11.2 证明可解析命令都有分派目标，逐命令核对[选项与上游测试入口](docs/COMMANDS.md)。
- [x] P11.3 在配置加载路径逐项比较选项值、类型、取反、重复和位置参数。
- [x] P11.4 扩展命令行的 Unicode 空白、数字键与数值表示、时间和参数分隔符边界。
- [x] P11.5 建立上游根与工作区原测、文档和冒烟测试的[独立基线](docs/UPSTREAM.md#p11-隔离回归)。仍保留两个联网冒烟文件的失败。
- [x] P11.6 交付源码与可重定位安装的 npm、npx、Node、Shell 入口。
- [x] P11.7 从原生入口移除编译器依赖，单独验证 JSON 标量解析与精确十进制运算。
- [x] P11.8a 修复带内置依赖的全局重装中旧链接遮蔽新包的问题。
- [x] P11.8b 构建离线可重定位的 Linux 安装包，进行双向安装与自替换回归。
- [x] P11.9a 接通上游冒烟工作区与开发、打包布局，校验版本来源和实际打包链路。
- [x] P11.9b 在解析时保留日志所需的参数形式。
- [x] P11.9c 接入启动与退出日志、错误提示、计时和安全清理，复跑两种冒烟布局。
- [x] P11.9d 核对全局替换时的 JS 加载、信号与退出。
- [x] P11.9e 复现代理冒烟，盘点大安装所需的离线包。仍缺 1,069 个已锁定包的字节。
- [x] P11.9f 全局安装 npm 时保留内置配置，核对链接和预演的写入范围。
- [x] P11.10a 记录[进程启动、大图、安装与内存基线](docs/PERFORMANCE.md)及多轮样本。
- [x] P11.10b 通过 OpenSSL 3 EVP 减少摘要子进程，核对六种算法的输出和拒绝路径。
- [x] P11.10c 减少解压子进程，保留输出上限与错误检查并重新测量。
- [x] P11.11a 按声明归属复核全部模块、私有定理和传递公理，建立[执行路径索引](docs/PROOFS.md)。
- [x] P11.11b 对照缓存分桶读取和实际安装日志，[补齐运行时约束](docs/PROOFS.md#p1111b-缓存与安装日志)。
- [x] P11.11c 核对[注册表选版与精度边界](docs/PROOFS.md#p1111c-注册表选版)，补齐回退排序的性质和差分。
- [x] P11.11d 对照实际调用复核[13 个外部接口](docs/NATIVE.md)，补齐 C 调用、输入输出和清理检查。
- [x] P11.11e 复核配置、清单与缓存文件写入的[目标及观察到的原始内容](docs/PROOFS.md#p1111e-文件写入)。
- [x] P11.12a 生成[工作区导出表](docs/WORKSPACES.md)，核对 Arborist 诊断参数解析。
- [x] P11.12b 建立独立的 Arborist 诊断入口，核对实际树、虚拟树和日志。
- [x] P11.12c.1 核对 Arborist 资助、许可证与五类只读索引。
- [x] P11.12c.2a 核对外部目录请求，证明按工作区重写文件依赖时的路径往返。
- [x] P11.12c.2b 核对 Arborist 理想树、选项和保存结果。
- [x] P11.12c.2c 核对 Arborist 的工作队列、分段计时与工作区警告。
- [x] P11.12c.2d.1 对照 JSON 解析失败时的 UTF-16 位置、原始与增强消息。
- [x] P11.12c.2d.2 核对错误位置、请求来源与未结束的计时器。
- [x] P11.12c.2e 核对 HTTP 和详细求解日志。
- [x] P11.12c.3a 核对未声明类型的预演、忽略脚本、离线等构造选项。
- [x] P11.12c.3b 核对 Arborist reify 和 prune 的本地安装、预演、清理和写入。
- [x] P11.12c.3c.1 核对注册表安装、缓存流的创建与回退。
- [x] P11.12c.3c.2 核对损坏缓存、归档摘要失败和离线错误。
- [x] P11.12c.3d.1a 核对严格脚本审查的选项、拒绝与撤销。
- [x] P11.12c.3d.1b 核对独立安装脚本的执行与执行环境。
- [x] P11.12c.3d.1c 核对重复的脚本授权参数。
- [x] P11.12c.3d.2 核对脚本失败、可选依赖和回滚诊断。
- [x] P11.12c.3e.1a 核对安装、写入和回滚的计时。
- [x] P11.12c.3e.1b 核对详细安装日志。
- [x] P11.12c.3e.2a 核对快速审计的清单、目标、重复禁用开关和隐私保护。
- [x] P11.12c.3e.2b 核对审计与写盘并行时的请求和计时日志。
- [x] P11.12c.3e.2c 核对非空报告与失败诊断。
- [x] P11.12c.4a 核对独立审计的依赖树、公告与报告。
- [x] P11.12c.4b.1 核对独立审计修复、再审计与保存。
- [x] P11.12c.4b.2a 核对修复中查询失败及不合法的第二份报告。
- [x] P11.12c.4b.2b 核对修复遇到元数据错误与无可用版本的行为。
- [x] P11.12c.4b.2c 核对依赖类型、别名和异常包元数据对修复的影响。
- [x] P11.12c.4b.2d 核对损坏归档和安装脚本失败时的审计修复。
- [x] P11.12d.1a 连接 Node 和 Lean，核对资金来源规范化、判定和对象引用。
- [x] P11.12d.1b.1 核对同步资金树、工作区、去重和对象共享。
- [x] P11.12d.1b.2 核对实际目录异步读取、程序入口和原版 TAP。
- [x] P11.12d.2a 核对组织与团队的参数、重载和请求构造。
- [x] P11.12d.2b.1 固定传输依赖，校验请求范围、凭据、缓存策略。
- [x] P11.12d.2b.2 核对 HTTP 响应、重定向和挑战。
- [x] P11.12d.2b.3a 核对流式条目、分块、事件顺序与查询投影。
- [x] P11.12d.2b.3b 核对两个公开库和原始 TAP。
- [x] P11.12d.2c.1 对照权限库、单次回退和变更保护。
- [x] P11.12d.2c.2 对照搜索库、查询与流式结果。
- [x] P11.12d.3a 核对版本决策、Git 规则、JSON 读取与写入。
- [x] P11.12d.3b 核对脚本环境、版本库接口和原版 TAP。
- [x] P11.12d.4a 核对归档字节传输。
- [x] P11.12d.4b 核对目录打包、写盘、缓存与脚本。
- [x] P11.12d.4c 核对多摘要与本地归档。
- [x] P11.12d.4d 核对远端与注册表打包。
- [x] P11.12d.4e–4f 核对 Git 来源、打包库入口与原版 TAP。
- [x] P11.12d.5a 核对补丁分类、文件对与格式化。
- [x] P11.12d.5b 核对归档筛选、顺序与覆盖。
- [x] P11.12d.5c.1 核对已安装包归档。
- [x] P11.12d.5c.2 核对普通目录、文件、Git、注册表和远端获取。
- [x] P11.12d.5c.3 核对公开差分入口和原测。
- [x] P11.12d.6a 核对撤回、元数据改写和归档删除。
- [x] P11.12d.6b 核对发布文档、字节、摘要、暂存与响应。
- [x] P11.12d.6c 核对来源证明和发布库原测。
- [x] P11.12d.7 核对执行库接口。
- [x] P11.12d.8 核对配置库的对象、方法、事件与状态变化。
- [x] P11.12d.9 核对 Arborist 库的对象、方法、事件与状态变化。
- [x] P11.12d 逐项复核库调用、输出、异常和流式接口。
- [x] P11.13a 在隔离的 Bash 环境复核安装与源码入口的路径转换。
- [x] P11.13b 复核前缀目录顺序、失效安装回退和可执行权限。
- [x] P11.13c 核对 JS 调度、同步回退、打包、安装与迁移。
- [x] P11.13d.1 复跑三套冒烟测试，扩展本地 ci 并消除依赖声明的重复扫描。
- [x] P11.13d.2 复用实际深度和路径排序键，核对理想树队列与 bin 归属。
- [x] P11.13d.3 复用词法路径，按实时目录树重算父节点与搜索路径。
- [x] P11.13d.4 校验依赖输入，复用相同结果，加入无锁安装的千包对照。
- [x] P11.13d.5 共享候选组初始树，核对请求顺序、复用和失败。
- [x] P11.13d.6 复用完整相等的声明列表和依赖边，降低多候选树的峰值内存。
- [x] P11.13d.7 复测冷热启动、大图和本地有锁、无锁安装。
- [x] P11.13e 验证开发版和迁移安装的工作区读写、安装、归档与 npx。
- [x] P11.13f 在嵌套依赖图复核批量缓存命中、共享归档和平台筛选。
- [x] P11.13g 补齐求解失败或完成后显示的 peer 依赖覆盖警告。
- [x] P11.13h 补全 ERESOLVE 错误、报告文件与冲突来源。
- [ ] P11.13 复核启动器与其他平台，重跑安装分发和冒烟测试。
- [ ] P11 交付、命令和选项矩阵、原测追踪、性能与跨平台复核。
- [x] P3 `version` 只读列表和 `--versions`。
- [x] P3 单包版本写入及关闭工作区同步时的逐包更新。
- [x] P3 本地 Git 检查、提交、标签和 `from-git`。
- [x] P3/P8 接入版本的三个 POSIX 生命周期钩子。
- [ ] P3–P11 按上述依赖推进。每项完成时补充实际证据。

### 当前证据及局限

| 证据 | 已检查的范围 |
| --- | --- |
| [名称解析定理](Vnpm/Proofs/Command.lean) | `select_exact` 证明有精确拼写时返回精确拼写。`select_sound` 证明返回值来自输入表，非精确结果必须是唯一匹配项。`resolve_mem` 证明可执行解析器的任意成功结果属于正式命令目录。前两条对任意拼写表成立，第三条使用当前目录。 |
| [Lean 测试](Tests/Main.lean) | 审计上述三个定理的传递公理依赖，检查 68 个正式名、56 个别名、歧义、大小写和未知名称。对应上游 `test/lib/npm.js` 中 `aliases and typos` 的名称部分，错误对象与退出行为待补。 |
| [差分测试](scripts/differential.py) | 对比固定提交的命令表、别名映射和 `deref` 的 509 个输入，包括全部非空前缀、驼峰变体和负例。对两个版本开关比较退出码、stdout、stderr 和空缓存，覆盖 `test/lib/cli/entry.js` 中 `exit early for --version` 的可观察行为。 |

这些定理不涵盖 JS 等价性、大小写转换正确性、I/O 或完整命令执行。特殊输入如 `constructor`、`__proto__` 在上游 JS 名称表中可命中继承属性并返回非字符串，Lean 目前当作未知名称。后续以真实 CLI 的错误行为另立回归用例。

### P1 参数扫描

- [Argv](Vnpm/CLI/Argv.lean) 用待取值的选项和扫描状态处理等号、组合短选项、重复设置、布尔否定、位置参数、分隔符和缩写错误。按上游顺序先查所有原始参数中的非法单连字符短写。
- [Argv 定理](Vnpm/Proofs/Argv.lean) 证明 `stopped_suffix`、`delimiter`、`delimiter_suffix`。在活动状态且没有待取值选项时读到 `--`，后续任意参数原样追加，选项和告警保持不变。这个命题只涉及扫描器，不涉及预检查。
- [argv 差分](scripts/check_argv.py) 比对 191 个键的取值类别、40 个短写和 871 组配置扫描的剩余参数、命令、版本判断、位置告警及缩写错误。另比对 10 组 CLI 提前退出。此处尚未比对所有配置值的类型转换。

### P2 路径与配置来源

- [分层查找](Vnpm/Config/Layers.lean) 接入 [CLI 执行路径](Vnpm/CLI/Dispatch.lean)。[优先级证明](Vnpm/Proofs/Config.lean) 给出查找成功与失败的充要条件。对已解析的绑定，返回值来自报告的来源，所有较高来源均无此键。所有 128 种来源存在性组合另有可执行回归。
- [目录选择证明](Vnpm/Proofs/Paths.lean) 覆盖显式前缀、最近标记和查找失败的回退值。文件类型、父目录枚举、Node 可执行文件路径以及文件读写属于未证明的运行环境。当前用 PATH 查找 Node 路径以推断默认前缀，找不到时取 vnpm 可执行文件路径。
- [命令差分](scripts/check_cli.py) 的 67 个 `prefix`、`root` 场景覆盖 POSIX 路径、环境、配置文件和错误。独立重建相同路径的临时项目，对照退出状态、输出流、文件内容、权限与链接。以 `logs-max=0` 隔离非确定性日志，尚未验证默认日志行为。
- [本地测试](Tests/Config.lean) 覆盖上游 `workspaces/config/test/env-replace.js` 的插值样例。尚未涵盖所有 INI、类型验证、认证、平台和 workspace 行为。公理审计已扩展至导入的 `Vnpm` 命名空间定理。

### P1 概览与快速帮助

- [帮助数据生成器](scripts/help_data.py) 从隔离副本提取命令和选项定义，记录在 [HelpData](Vnpm/CLI/HelpData.lean)，上游许可见 [npm-LICENSE](docs/npm-LICENSE)。[Usage](Vnpm/CLI/Usage.lean) 在运行时组合参数、互斥选项、别名、子命令和说明。
- [分派证明](Vnpm/Proofs/Usage.lean) 的 `lookupDoc_sound` 保证命令名和父级名称均匹配，`route_help_no_run` 保证传入帮助标志后分派不会选择执行分支。对照上游现有两层目录，未扩展到任意层级。
- [105 组进程差分](scripts/check_cli.py) 包含全部 79 条命令路径、短写、长列表、无参数、缺失及错误子命令。临时复制 vnpm 到隔离副本的同一安装根，直接比较含绝对路径的页脚。当前验证非 TTY 输出，终端列数的获取和主题浏览仍待接入。

### P1/P3 有序 JSON

- [有序 JSON](Vnpm/Data/Json.lean) 供诊断和包清单共用。保留字段顺序、重复键的最后值、数字索引顺序和可选 BOM。[字段更新定理](Vnpm/Proofs/Json.lean) 证明 `put` 后查找目标键得到新值，其他键的查找不变。该函数已用于组装 [JSON 错误](Vnpm/CLI/Diagnostics.lean)。
- [数据差分](scripts/check_data.py) 在隔离环境对照 Node 的 JSON.parse / JSON.stringify，152 组包含全部 ASCII 字符、嵌套、重复键、控制字符和非法输入。对象与数组最大嵌套默认 1024。数值沿用 Lean 十进制模型，超大数、浮点舍入、孤立代理项和 JS 的完整等价性尚未覆盖。

### P1 未知命令和建议

- [建议](Vnpm/CLI/Suggest.lean) 按 UTF-16 单元计算编辑距离，候选依次来自命令、脚本和可执行文件。仅在需要时读取 [包清单](Vnpm/Runtime/Manifest.lean)。[定理](Vnpm/Proofs/Suggest.lean) 保证最多返回三项，所有结果来自候选集且通过严格阈值。编辑距离算法的最优性尚未证明。
- [数据对照](scripts/check_data.py) 比较 1369 组编辑距离和 480 组内置命令建议。[进程差分](scripts/check_cli.py) 比较 31 组错误诊断，包括别名歧义、Unicode、清单损坏、显式空脚本及脚本顺序。尚缺 `directories.bin` 自动扫描、完整清单规范化和继承属性名的 JS 异常。

### P1 文档搜索

- [帮助搜索](Vnpm/Commands/HelpSearch.lean) 从两级 Markdown 目录读取帮助，去掉页头，保留命中行前后文并按关键词数、命中数和上下文长度排序。[证明](Vnpm/Proofs/HelpSearch.lean) 保证最多十项，每一项都来自输入文档且正文含至少一个查询词。尚未证明排名最优或 Unicode 大小写完全匹配。
- [搜索差分](scripts/check_help.py) 默认使用固定提交的 9 个原测样本，检查原有 20 组进程结果，另加 4 组默认并发下无同分的查询。另用 `python3 scripts/upstream.py check-docs` 在完整的 87 篇生成文档上检查 9 组查询。Node 并行读取会使完全同分的顺序变化，重复执行 `help-search npm-extension` 可观察。原测样本中的 `help-search exec` 也出现过 `exec` 与 `extra-useless` 互换。两套语料的同分测试均对两个进程都设置 `UV_THREADPOOL_SIZE=1`，保留原始字节比较。vnpm 对同分项稳定保留读取顺序，当前用文件路径排序来读取。

### P1 手册页选择

- [Help](Vnpm/Commands/Help.lean) 处理数字章节、命令别名、`package.json`、常见的[文件名通配符](Vnpm/Data/Glob.lean)与查看器选择。只从枚举到的手册页中选取候选。多个词或找不到手册时进入 Markdown 搜索。生成资源的步骤见 [README](README.md)。
- [选择定理](Vnpm/Proofs/Help.lean) 的 `select_lowest` 保证选中项来自输入、符合过滤条件且编号不大于任何其他匹配项，`disabled_browser_prints` 保证浏览器模式下禁用浏览器只生成输出动作。
- [查看器差分](scripts/check_help.py) 用临时程序记录参数，覆盖 20 组 man、woman、文件 URL、非零退出和可执行文件缺失。另在完整生成文档上跑同一批用例。运行时直接传递独立参数，不解释 shell 表达式。外部真实查看器、复杂扩展 glob、浏览器自定义命令和非 POSIX 平台尚未完整验证。

### P1 Shell 补全

- [补全协议](Vnpm/Commands/Completion.lean) 按光标位置解析部分单词，区分名称、命令专属选项、别名和值的位置。支持静态子命令、配置键、帮助主题、shell 配置文件和项目脚本。动态包名、网络、安装图候选分属后续阶段。
- [补全证明](Vnpm/Proofs/Completion.lean) 保证过滤后恰好保留匹配当前前缀的候选，命令候选来自正式目录或已知拼写。没有给出完整 nopt 等价性证明。
- [差分](scripts/check_completion.py) 比较 88 个进程场景，包括空补全、光标位于单词中间、Fish 描述、`--`、`trust` 专用选项和 `stage` 空定义错误。检查 [npm shell 资源](resources/completion.sh) 与固定提交逐字节一致，许可见 [npm-LICENSE](docs/npm-LICENSE)。另在不加载用户配置的 Bash 中执行 vnpm 输出的回调，PATH 仅含名为 npm 的临时 vnpm 链接。未改写系统命令和真实 shell 配置。尚未复验 zsh、Windows 和断管错误。

### P2 工作区根探测

- [模式和成员](Vnpm/Config/Workspaces.lean) 及[目录读取](Vnpm/Runtime/Workspaces.lean) 处理数组和 `packages` 对象、正反模式、重复路径与包名冲突。按最近父级查找，切换到根目录加载项目配置，隐式成员保留在默认层。显式 workspace 取值仍然有更高优先级。
- [工作区定理](Vnpm/Proofs/Workspaces.lean) 证明成员校验成功时名字无重复，排序输出来自候选且满足过滤条件，成员路径匹配是提升到根的充要条件，显式前缀关闭探测。
- [51 组进程对照](scripts/check_workspaces.py) 检查嵌套工作区、命令行覆盖、子包配置告警、坏清单、同名冲突和补全。暂未覆盖所有 minimatch 语法、区域排序或符号链接行为。目录遍历忽略 `node_modules`，不递归进入目录链接，达到 512 层深度限制明确报错。

### P2 配置读取与列表

- 从固定基线提取 [191 个默认配置定义](Vnpm/Config/DefaultData.lean)，按环境计算主目录、编辑器、作用域、代理和前缀相关路径。[读取和列表](Vnpm/Commands/Config.lean) 接入 `config get`、`get`、`config ls/list`、长输出和 JSON。文本短列表单独运行隔离环境的 `node --version` 获取本机版本，信任 PATH 指向的 Node。
- [显示约束](Vnpm/Proofs/Display.lean) 的 `getLines_public` 证明多键查询成功必须全部通过隐私检查，`publicJson_excludes` 证明每个 JSON 字段均不是受保护键且通过值检查。只覆盖项目定义的[遮盖规则](Vnpm/Config/Redact.lean)。尚未证明能识别任意秘密或覆盖所有输出渠道。
- [配置读取差分](scripts/check_config.py) 的 91 组检查覆盖全量公开默认值、环境、来源、重复选项、作用域、合成凭据、URL 和受保护键拒绝。当前 URL 解析覆盖常用绝对地址，尚未实现完整 WHATWG 规则。代理环境值和数组内的敏感文本也会遮盖，可能比上游更保守。还需补全配置域校验和环境导出。

### P2 配置写入与删除

- [变更计划](Vnpm/Config/Edit.lean) 接入 `config set`、顶层 `set`、`config delete/del/rm`。区分不允许设置的键与只告警的非法值。保留各层的未展开内容，通过 [INI 编解码](Vnpm/Config/Ini.lean) 存回数组、分节和环境变量引用。
- [写入定理](Vnpm/Proofs/Edit.lean) 约束赋值后的查找、删除键的缺失、成功批次内所有键通过校验，以及用户文件权限参数为 0600。文件操作仍依赖操作系统。在目标目录独占创建临时文件，刷新后重命名，检查读取内容有无变化。没有跨进程锁，检查与重命名之间仍有竞争窗口。未保证特殊文件、硬链接、ACL 或所有嵌套 INI 节与上游一致。
- [67 组配置变更对照](scripts/check_config.py) 覆盖临时用户、全局和项目文件，含权限、符号链接、空文件删除、非法批次无部分写入及弃用告警。另由 [Lean 测试](Tests/Edit.lean) 检查文件已变化时拒绝写入。

### P2 认证配置修复

- [诊断和迁移](Vnpm/Config/Auth.lean) 逐文件检查旧式键，按注册表目录生成目标键。过滤显式 `--location`，同时保留其他来源中已有的目标值。文件之间没有原子事务。只验证配置内容，未实现联网认证。
- [证明](Vnpm/Proofs/Auth.lean) 约束实际迁移单步。移除源键，对不同的目标键，已存在或其他来源已占用时保留原值，否则迁移原始值。未证明 URL 全域规范化、所有诊断不泄漏或多步全局等价。
- [54 组认证差分](scripts/check_config.py) 覆盖无改动、各层修复、全局模式、仅特定位置、证书和密码配对、同名目标冲突、错误 JSON、端口和路径，使用合成凭据。[单测](Tests/Auth.lean) 另核对修复计划和诊断内容。

### P2 配置编辑器

- [编辑计划](Vnpm/Config/Editor.lean) 排序现有配置，附加 191 项带注释的定义默认值。按照上游用空白切分编辑器参数，将路径单独追加，直接创建进程。运行环境和编辑器受信任。未实现进度显示的内部暂停事件或异常信号映射。
- [证明](Vnpm/Proofs/Editor.lean) 检查成功调用的最后一项参数是目标路径，每项默认值模板以注释开头。[13 组差分](scripts/check_config.py) 通过临时编辑器逐字节核对模板、实参、输出、退出和文件模式，覆盖已有文件、空文件、路径含空格、环境默认值和非零退出。

### P2 配置域与依赖类型

- [校验](Vnpm/Config/Validation.lean) 检查枚举、数值、布尔值、常见 URL 和路径，区分可见的原始配置与普通命令校验后的配置，显式命令行选项优先于互斥的环境配置。[依赖选择](Vnpm/Config/Dependencies.lean) 逐层计算 `include` 和 `omit`，包括弃用的开发、生产和可选依赖开关。
- [相关定理](Vnpm/Proofs/Validation.lean) 证明成功的互斥检查满足两两约束，保留的环境项未被命令行互斥项遮盖，接受值来自成功的检查，以及去重后省略项的充要条件和两表互斥。配置值使用可判定相等生成的布尔相等，原有禁用浏览器定理的结论保持不变。
- [176 组校验对照](scripts/check_config.py) 从上游定义枚举固定值域和互斥对，比较命令行、环境、文件、弃用提示以及非法级别退出。仍需补齐日期、本机地址、复杂数字转换、错误组合的优先顺序和所有日志级别。

### P2 显式工作区筛选

- [选择器](Vnpm/Config/WorkspaceSelection.lean) 按 `lib/utils/get-workspaces.js` 解析包名、绝对路径、相对路径及父目录过滤，按筛选顺序去重，处理 `include-workspace-root`、根重名及空结果。[证明](Vnpm/Proofs/WorkspaceSelection.lean) 给出匹配的充要条件、选择成功非空和禁用根时所有结果均来自成员表。
- [108 组工具函数对照](scripts/check_workspaces.py) 在相同临时目录读取真实工作区树，逐项比较有序名称、路径或错误码和文本。包含从成员目录、根目录外及父目录调用的情形。仍受 [路径模式](Vnpm/Data/PathGlob.lean) 语法与 POSIX 范围限制。

### P3 清单路径

- [Query](Vnpm/Package/Query.lean) 对照 `lib/utils/queryable.js` 实现点号与方括号、数组投影、追加、按下标删除和强制覆盖。按路径顺序检查类型冲突及禁止键。使用不可变 JSON，失败不返回部分修改的对象。
- [定理](Vnpm/Proofs/Query.lean) 证明成功修改时每个解析所得的路径分量均通过禁止键检查，包括强制覆盖与删除。另证明对象写入及删除后的查找、有效下标读取和可表示长度处的追加。尚未证明字符串路径解析与上游等价。
- [986 组工具函数对照](scripts/check_data.py) 比较序列化结果或完整错误码和文本。[单测](Tests/Query.lean) 另验证单次补齐超过 100 万项的稀疏数组显式失败。极端数值键、无法独立表示的 UTF-16 代理项、特殊括号嵌套及非索引数组属性仍有边界。

### P3 清单读取与显示

- [pkg get](Vnpm/Commands/Pkg.lean) 支持单字段、多字段、完整清单、工作区结果聚合和错误分流。实际读取经 [Document](Vnpm/Package/Document.lean)，[证明](Vnpm/Proofs/Document.lean) 成功解码保留文件路径、原文和解析结果，失败时诊断模块无法将输入变为成功。
- [147 组 CLI 差分](scripts/check_pkg.py) 比较缺文件、目录、BOM、语法错误、数组投影、工作区筛选、全局模式、ANSI 和 JSON。另有 [102 组错误和 261 组显示样本](scripts/check_data.py)，对照本机 Node 的 JSON 错误、固定 `json-parse-even-better-errors`、`util.inspect` 和字符串转换。
- [错误定位](Vnpm/Data/JsonError.lean) 和[文本格式](Vnpm/Data/Inspect.lean) 由 Lean 实现。暂未覆盖版本不同的 V8 错误文本、全部 Unicode 上下文截取、超长字符串和终端显示宽度。工作区批处理仍需扩展失败时已输出部分的处理。

### P3 清单修改

- [更新计划](Vnpm/Package/Update.lean) 依次应用参数，校验 `scripts` 和 `workspaces`，整理四类依赖并消除可选依赖重叠。[格式检测](Vnpm/Package/Format.lean) 保留紧凑布局、换行及缩进，忽略首尾空白相同的写入。原文变化时拒绝覆盖。
- [证明](Vnpm/Proofs/Update.lean) 约束一次写入必须经过非空参数的完整处理和规范化，成功规范化已通过字段校验，排序不改变成员，写入内容符合格式且有实际差异。未证明排序与全语言环境一致。
- [101 组进程对照](scripts/check_pkg.py) 包括嵌套对象、脚本类型、保留额外字段、JSON 参数、禁止键、文件模式、链接、换行、工作区和中途失败。清单沿用原文件就地写入，I/O 故障可能中断写入。按上游顺序依次保存工作区，后续失败不回滚之前已成功保存的工作区。

### P3 SemVer 解析与比较

- [完整版本](Vnpm/SemVer/Version.lean) 按基线的 `semver@7.8.6` 支持严格和宽松模式、清理、预发布、构建信息、UTF-16 长度和主版本分量上界。配置校验使用同一解析器。新增 15 组 `init-version` 进程用例。
- [排序](Vnpm/SemVer/Order.lean) 对常规标识使用字典序。对大数字按 JS 有效精度舍入，按上游在首个不同标识处停止。[证明](Vnpm/Proofs/SemVer.lean) 覆盖数值分量边界、比较自反、交换方向、忽略构建信息。预发布数字均为标准十进制拼写且小于 9007199254740991 时，还证明排序键相等的充要条件、严格及非严格传递性。未证明整个解析器等价。
- [固定库差分](scripts/check_semver.py) 覆盖 1,119 组版本解析和 3,481 对比较。[反例](Tests/SemVer.lean) 为 `1.0.0-9007199254740992.1`、`1.0.0-9007199254740993.5`、`1.0.0-9007199254740992.9`。上游前两项和后两项各自比较相等，首项却小于末项。后续选择算法不得无条件依赖传递性。

### P3 清单修复

- [pkg fix](Vnpm/Package/Fix.lean) 顺序处理 bin、名称与版本、捆绑列表、脚本路径、仓库和依赖。常见 [Git 托管地址](Vnpm/Package/Hosted.lean) 用纯函数解析，未验证全部提供商、编码与认证形式。检查 bin 文件只探测存在性，不执行脚本。[Node 环境接口](Vnpm/Runtime/Node.lean) 在清空继承环境后执行固定元数据查询，内置模块名和运行时版本取决于本机 Node。
- [证明](Vnpm/Proofs/Fix.lean) 覆盖包名成功返回时的约束、脚本对象及非可选依赖中的值为字符串、保留的捆绑列表为数组。未声明所有修复都幂等。[59 组对照](scripts/check_pkg.py) 包含上游 `pkg.js` 的 `fix` 用例和工作区、异常、脚本、依赖、bin、仓库与换行。

### P3 版本报告

- [version](Vnpm/Commands/Version.lean) 和 `--versions` 按工作区、根包、npm、运行时信息的顺序覆盖同名项。根包使用普通 JSON 解析，读取或解析失败时按上游忽略。运行时元数据由本机 Node 提供。
- [证明](Vnpm/Proofs/Version.lean) 覆盖聚合时忽略缺少字段的包、有效键的写入及运行时不含 npm 键时 npm 版本优先。[76 组进程对照](scripts/check_version.py) 覆盖文本、JSON、缺失或异常清单、同名项、全局模式、工作区与参数错误。

### P3 版本递增

- [increment](Vnpm/SemVer/Increment.lean) 支持三个正式递增操作、预发布系列、`pre` 与 `release`。处理预发布前缀、末位可递增数字、从 0 或 1 起算和省略计数。[5,016 组数据](scripts/check_semver.py) 各比对两种解析模式及三种计数设置。
- [证明](Vnpm/Proofs/Increment.lean) 表明 `major`、`minor`、`patch` 成功返回的版本在实际比较器下严格增大，包括原输入为预发布的情形。该性质不能直接扩展到 `pre` 或更换预发布前缀。上游对达到安全整数上限的主版本仍可递增，结果可能无法再次解析。

### P3 版本写入

- [选择并保存新版本](Vnpm/Package/Bump.lean)，兼容显式版本、预发布、允许相同版本、标签前缀、未知字段和换行。按上游更新已有的 `package-lock.json`，锁读取或写入失败不阻止清单更新，不改 `npm-shrinkwrap.json`。工作区逐个处理，后续失败不会回滚前序写入。
- [证明](Vnpm/Proofs/Bump.lean) 覆盖禁止相同时的结果、设置版本、移除顶层 `_id`、保留其他字段、同步已有锁根条目及保留其他锁成员。[94 组进程对照](scripts/check_version.py) 在临时目录禁用 Git 和脚本，覆盖错误、原始输出与文件内容。默认工作区同步见 P3/P7 的工作区更新。

### P3 本地 Git 与版本标签

- [提取标签版本](Vnpm/SemVer/Coerce.lean) 覆盖从左到右的模式。[648 组输入](scripts/check_semver.py) 各对照严格、宽松与是否包含预发布四种组合。未实现不在该调用路径的从右查找。
- [Git 计划](Vnpm/Package/GitPlan.lean) 与 [Git 进程](Vnpm/Runtime/Git.lean) 处理 `from-git`、跟踪文件变更、强制执行、清单和锁暂存、提交及标签。[证明](Vnpm/Proofs/GitPlan.lean) 约束禁用时步骤为空、未强制时拒绝脏树、锁暂存条件、提交与打标签顺序。Git、身份、钩子、签名及并发状态属于环境假设。失败时上游可能已写文件或提交，未保证原子性。
- [30 组本地 Git 对照](scripts/check_git.py) 固定身份和时间，用独立管理目录排除索引中依赖 inode 和时间的缓存，比较全部项目文件、退出和输出、引用、Git 对象、索引条目及状态。另有 7 组找不到 Git 或仓库的进程对照。签名仅核对参数，不使用真实密钥。

### P2 配置环境导出

- [Export.apply](Vnpm/Config/Export.lean) 在配置加载与扁平化之间按 `set-envs.js` 的时序生成变量。保留环境源已有值，处理 CLI 恢复默认、数组双换行、假值、HOME、前缀及执行路径。禁止导出的七个选项随固定定义表生成。[116 组差分](scripts/check_env.py) 对照真实配置库加载后的全量键值。
- [证明](Vnpm/Proofs/Export.lean) 约束新增变量的键和编码、私有前缀及弃用/禁用项排除、环境来源不重复覆盖。该规则不清洗调用者已提供的环境。测试使用合成环境和测试值。后续命令设置的 `COLOR`、用户代理、脚本事件及包字段单独核对。

### P3 与 P8 共用的生命周期

- [版本计划](Vnpm/Lifecycle/Version.lean) 在写入前运行 `preversion`，随后是 `version`，Git 步骤之后才有 `postversion`。[证明](Vnpm/Proofs/Lifecycle.lean) 覆盖忽略脚本、脚本来源、移除脚本步骤后的写入与 Git 顺序、包环境只依赖五个指定字段。
- [POSIX 进程](Vnpm/Runtime/Script.lean) 继承标准流，生成命令、包和事件变量。`npm_execpath` 指向运行中的 vnpm，避免调用原版 npm。PATH 包含各级 bin 和约定的 node-gyp 路径，独立发行尚未提供 node-gyp。脚本及 Git 钩子可执行任意项目命令，请只在可信项目使用。
- [75 组受控脚本](scripts/check_lifecycle.py) 覆盖顺序、日志去重、忽略、环境、退出与文件轨迹。另有 7,502 个 shell 参数和 192 组包环境对照。[Git 套件](scripts/check_git.py) 在前述 30 组上追加 8 组与钩子交叉的测试。待核对信号转发、脚本改写清单时的并发保护、CI 用户代理和 Windows shell。

### P3 版本范围与候选选择

- [语法](Vnpm/SemVer/RangeSyntax.lean) 和 [解析](Vnpm/SemVer/RangeParse.lean) 支持比较符、部分版本、通配符、脱字符、波浪号、连字符、合取与析取。[范围求值](Vnpm/SemVer/Range.lean) 逐分支检查预发布条件，按输入顺序保留同优先级的首个原拼写。
- [证明](Vnpm/Proofs/Range.lean) 覆盖成功解析后分支非空、预发布匹配需在同一分支出现相同数字三元组、选择返回输入中的满足项、无结果当且仅当无满足项。所有匹配候选的预发布数字均满足前述常规条件时，最高/最低选择还支配全部匹配项。未假定一般情形的传递性。
- [差分](scripts/check_semver.py) 对 1,366 组范围及候选列表比较规范化、匹配与两端选择，另有 6,500 组固定种子的语法组合。每组均覆盖严格/宽松与是否接受预发布。上游 `validRange(">=v0.0.0")` 返回 `>=0.0.0`，再次处理会得到 `*`。保留该回归，不宣称原始范围的格式化普遍幂等。尚未覆盖全部畸形输入和交集、子集等库接口。

### P3 包名与注册表依赖

- [校验](Vnpm/Package/Name.lean) 区分新包和旧包规则。内置模块名单来自基线中的 `validate-npm-package-name`，与 `pkg fix` 读取本机模块名的逻辑独立。以 [670 组字符串](scripts/check_spec.py) 对照错误、警告与新旧判定。非 ASCII 大小写映射仍需扩展。
- [请求拆分](Vnpm/Package/Spec/Request.lean) 区分命令行和依赖表。对注册表输入按[完整版本、范围、标签](Vnpm/Package/Spec/Registry.lean) 顺序分类。[证明](Vnpm/Proofs/RegistrySpec.lean) 覆盖有名请求的名称有效性、分类条件、标签字符集及包 URL 的类型与名称要求。949 组差分包括错误、作用域、转义、两种注册表 URL。

### P3 本地与远程依赖规格

- [统一入口](Vnpm/Package/Spec.lean) 为命令行和清单解析同一组来源。别名保留目标请求和版本约束。本地路径分别计算存入清单的地址与读取时的绝对路径。[Git 解析](Vnpm/Package/Spec/Git.lean) 区分托管平台、普通 URL 和 scp 语法，处理分支、版本范围、子目录和未知键告警。
- [证明](Vnpm/Proofs/Spec.lean) 保证成功构造的别名只指向有名注册表请求，约束保持一致。本地读取路径以斜线开头，Git 属性累积不会同时产生非空提交引用和非空版本范围。
- [1,996 组对照](scripts/check_spec.py) 比较 `npm-package-arg` 的字符串形式、完整公开 JSON、成功时的告警和失败时的错误码与消息。保留 Git 抓取路径的点段消除回归。只解析字符串，无网络和磁盘抓取。未覆盖 Windows 路径、完整 WHATWG URL、所有托管站变体或出错前已发出的告警。

### P3/P4 清单规范化

- [通用步骤](Vnpm/Package/Normalize.lean) 对齐 `@npmcli/package-json` 的同步内存处理和文件读取后的处理，区分元数据清理与 bin 转换，按上游顺序处理捆绑、覆盖、可选依赖、脚本与资助信息。目录 bin 的枚举和 I/O 另行处理。
- [证明](Vnpm/Proofs/Normalize.lean) 包括普通依赖中删去可选依赖的精确条件及重复过滤的幂等性，元数据步骤去掉除重建的 `_id` 以外的下划线键，脚本对象恰好保留字符串项。[840 组差分](scripts/check_normalize.py) 每组比较两条路径的序列化内容与键顺序。尚未覆盖所有非对象清单和异常字段类型。

### P3 非交互初始化

- [默认模板](Vnpm/Package/Init/Template.lean) 和 [元数据处理](Vnpm/Package/Init/Metadata.lean) 支持 `init -y` 和 `--force`。从[本地目录](Vnpm/Runtime/PackageFacts.lean) 推断入口、bin、测试工具、README、Git origin、类型声明与 gyp 脚本。只生成脚本内容。新文件通过检查后暂存并重命名，已有文件保留格式并在写前核对原内容。预览独立按两空格缩进。
- [证明](Vnpm/Proofs/Init.lean) 保证私有标志应用时保留已有值，缺失时区分默认值与显式配置，存在 `index.js` 时优先选它，已有安装钩子或禁用 gyp 时不生成默认构建命令。
- [139 组进程差分](scripts/check_init.py) 对照上游 `classic npm init -y`、`init-private` 等路径，覆盖新文件、原有字段、环境与项目配置、错误、权限、链接和不同目录布局。后续的交互、工作区和外部初始化器见 P3 与 P8。仍待接入自定义 JS 模板。目录 bin 枚举不递归跟随链接，不通过 README 链接取描述。极端目录顺序、无权限、复杂作者与 URL 仍需扩展。

### P3 工作区初始化

- [工作区计划](Vnpm/Package/Init/Workspace.lean) 先检查严格模式下的[项目脚本配置冲突](Vnpm/Lifecycle/Policy.lean)，再按输入顺序运行模板。传入 `--no-workspaces-update` 时可以创建嵌套目录、先初始化根、复用已有 glob 或添加相对路径。跟上游一样，前面已写入的清单不会因后续成员失败而回滚。
- [定理](Vnpm/Proofs/InitWorkspace.lean) 给出策略拒绝的充要条件、模板目录顺序与更新模式约束、已有路径覆盖条件、成功追加后保留原工作区列表为前缀。[50 组差分](scripts/check_init.py) 包括缺根、成员错误、重复路径、模式冲突和严格模式拒绝后的文件快照。模板执行后更新依赖树的用例见 P3/P7 的工作区更新。

### P3 交互初始化

- [模板问答](Vnpm/Package/Init/Prompt.lean) 按原清单挑选提示项，提供默认值、错误重问、预览和确认。仅确认后按 `@npmcli/package-json` 的顺序写入。用[固定清单](Vnpm/Package/LicenseData.lean) 校验 [SPDX 表达式](Vnpm/Package/License.lean)，另支持 npm 的非 SPDX 特殊值。仅验证输入语法。
- [证明](Vnpm/Proofs/Prompt.lean) 包括回答成功的名称、版本、许可证条件，执行保存计划当且仅当收到以 y 开头的确认值并返回重排后的清单。空行采用默认 yes，EOF 不产生写入。表达式扫描若成功则剩余步数足够关闭当前深度的括号。
- [35 组管道交互](scripts/check_prompt.py) 在每个提示后写一行，核对完整输出、输入中断、拒绝、重试及磁盘内容。[3,179 组许可证对照](scripts/license_data.py) 覆盖当前及已弃用标识符、例外、无效表达式。未覆盖 TTY 行编辑、信号、中间粘贴多行和自定义 JS 模板。外部初始化器见 P8。

### P3/P8 初始化器参数

- [创建请求](Vnpm/Package/Init/Create.lean) 支持普通包名、作用域、指定版本与托管 Git。拒绝本地 tarball 等不支持的来源。有效请求由 P8 接入本地与注册表执行器，详见外部初始化器。
- [证明](Vnpm/Proofs/Create.lean) 检查无作用域包的名称变换，计划保留额外参数和三态隐私选项。[216 个参数组合](scripts/check_create.py) 在隔离上游副本的 `libnpmexec` 入口截获调用，核对命令数组和选项。另有 36 组无效请求通过真实 CLI 比较诊断及无写入。

### P4 锁文件来源与格式

- [读取](Vnpm/Runtime/Lockfile.lean) 按固定提交的 `Shrinkwrap.load` 选择 `package-lock.json`，不采用根 `npm-shrinkwrap.json`。记录附加 Yarn 文件是否非空。保留[格式和原始版本](Vnpm/Lockfile/Load.lean)，区分缺失、空、读取异常、解析失败和致命的未来版本错误。默认输出 v3，保留 v2 到 v4，v1 单独标记转换。隐藏锁的目录时效检查、Yarn 内容解析与补丁及扩展的 v4 写入另行验证。
- [定理](Vnpm/Proofs/Lockfile.lean) 证明固定输出版本时锁头规范化幂等，四个目标键内容正确，其他键查找不变。未来格式拒绝优先于指定输出版本，隐藏锁始终选择 v3，虚拟加载的存在性检查恰在从磁盘读到有效数据时放行。
- [334 组差分](scripts/check_lock.py) 包含 274 个合成场景和固定提交中无需递归转换的 60 份 Arborist 锁文件。逐字比较 `Shrinkwrap.load` 的内存数据序列化、原始及目标版本、附加元数据、文件名、缩进换行与错误，并比较读取前后的目录快照。[冲突处理](Vnpm/Lockfile/Conflict.lean) 处理常见的两方和三方标记。复杂数组变更、异常类型、文件权限和字符串数值转换仍有边界。

### P4 旧版锁转换与位置查找

- [递归转换](Vnpm/Lockfile/Legacy.lean) 展开 `dependencies`，根据 [version、from、resolved、integrity](Vnpm/Lockfile/Spec.lean) 推断目标，重建目录链接、包名、版本与根清单元数据。按[候选目录](Vnpm/Graph/Location.lean) 寻找 `requires` 指向的最近包，按标志区分依赖类型，没有目标时保留声明。
- [查找定理](Vnpm/Proofs/Location.lean) 给出成功和失败的充要条件，命中的实际值来自索引，前序目录都没有对应项。[转换证明](Vnpm/Proofs/Legacy.lean) 覆盖查找存在性、缺失依赖分类和转换标记，转换完成后重入不会再次展开，保留原始和选定的版本。未证明生成索引与任意旧锁的语义等价。
- [锁文件对照](scripts/check_lock.py) 增加全部 34 份需要转换的旧锁和 109 组组合用例，现有 477 组，包括固定提交的全部 94 份同名 Arborist 样本。测试不执行 fixture 的脚本。输入 JSON 的深度限制继续适用，异常递归链接明确失败。

### P4 隐藏锁时效

- [目录遍历](Vnpm/Runtime/Hidden.lean) 收集包、作用域、链接目标与额外目录的状态，处理 `.store` 和根目录外的成员。[检查](Vnpm/Lockfile/Hidden.lean) 以毫秒四舍五入，允许目录修改时间比锁晚 10 毫秒。只改包内文件不一定改变目录时间。隐藏锁失效时清空可用数据并保留失败原因。
- [证明](Vnpm/Proofs/Hidden.lean) 给出成功使用隐藏锁的充要条件。所有已观测目录的修改时间在上限内，普通包目录有锁记录，每个锁位置均有观测。文件系统读取和快照的一致性不在证明内。
- [73 组对照](scripts/check_hidden.py) 覆盖 10.3 和 10.6 毫秒边界、缺失和多余位置、嵌套包、符号链接、环、目录、未来版本与读取失败。仅在 POSIX 上验证，链接按实际最终路径解析，深度上限 512。多个并发错误的先后次序和检查期间的目录变化尚未保证一致。

### P4 锁数据写回

- [格式转换](Vnpm/Lockfile/Serialize.lean) 支持已加载且尚未挂接新树的锁。普通锁中补丁和清单扩展状态触发 v4 与告警，隐藏锁仍为 v3。[写入](Vnpm/Runtime/SaveLock.lean) 复查读取时内容后保存 npm 锁。按 `json-stringify-nice` 处理首选字段、非对象和对象、[英文 ASCII 顺序](Vnpm/Data/Collate.lean)、数字键与换行。
- [证明](Vnpm/Proofs/LockSave.lean) 覆盖升级条件、写出的版本、隐藏锁排除根记录和旧表、普通锁 v1/v2 与现代格式的表投影。[181 组写回对照](scripts/check_lock_save.py) 含全部 94 份原始锁及格式选择、文件权限、警告和字段排序。每次从相同初始路径独立重建临时目录。只测读取后保存，未覆盖重新挂树生成旧表、Yarn 写回、隐藏锁写失败时的删除行为、所有 Unicode 排序和并发写入。

### P4 依赖声明与优先级

- [依赖声明](Vnpm/Graph/Dependency.lean) 按 Arborist 的 Node 构造及工作区注册顺序收集有效边。先校验清单，工作区优先，普通同名声明以后加载者为准。保留 `acceptDependencies`、可选 peer、顶层开发依赖及 `.store` 的语义。[定理](Vnpm/Proofs/Dependency.lean)证明组装后键唯一、替换顺序和工作区边不会被后续声明移除。
- [1,080 组声明对照](scripts/check_graph.py) 比较上游 Node 的有序边和构造错误。普通键使用 ASCII 小写折叠，上游 CIMap 的 Unicode NFKD 与完整大小写仍待补齐。此步尚不负责把边指向安装位置。

### P4 依赖有效性

- [有效性检查](Vnpm/Graph/Validity.lean) 实现版本与范围、别名、标签、远程源、目录链接、归档和 Git 的匹配，处理锁中分支名、请求方 tarball 目录和备用范围。[证明](Vnpm/Proofs/Validity.lean)刻画名称与主备规格的接受条件、解析错误保留、目录和归档链接约束、缺失及 peer 本地安装错误。
- [2,876 组差分](scripts/check_graph.py) 同时检查 `dep-valid.js` 的返回值、附加错误中的原规格、错误码与消息。标签只核对是否解析为远程来源，与上游离线检查一致。此处只比较 Git 来源和标识文本，不检验制品内容。覆盖规则、嵌套 bundle、恶意损坏的 resolved 字段和源目录相对路径仍需结合建图验证。

### P4 有限依赖图

- [建图](Vnpm/Graph/Tree.lean) 分离安装位置、物理目标、直接父包和文件系统祖先。逐层查找最近的同名安装槽，即使该版本无效也不改选远处的有效版本。保存有序出边、反向边及显式缺失项，环由有限位置引用表示。[证明](Vnpm/Proofs/Tree.lean)覆盖查询失败的充要条件、每条声明均有对应边，以及 `Tree.connect` 缓存的每条已解析出边在同一节点表内有目标。
- [224 组构图对照](scripts/check_graph.py) 用上游 Node 和 Link 直接建图，检查逐节点身份、父子关系、别名、来源、工作区、反向边集合与有序出边，包含自环、相互引用、作用域和外部目标。反向关系按来源及名称排序比较，暂不承诺插入时序。此层接收独立的节点记录，尚需从锁文件和文件系统获取输入。

### P4 依赖标志传播

- [工作列表](Vnpm/Graph/Flags.lean) 从根节点出发沿依赖和链接传播五个标志，保留可选 peer 对 extraneous 的特殊规则，处理开发与可选路径的交集。耗尽步数明确报错。[定理](Vnpm/Proofs/Flags.lean)证明每次改变标志的交运算都减少置位数、两条约束的作用顺序可交换、可选 peer 不清除 extraneous，以及计算成功不改变节点和边。
- [524 组对照](scripts/check_graph.py) 直接调用上游 `calc-dep-flags.js`，逐节点比较五个布尔值及原图。含有环、孤立包、共享目标与多条路径。工作上限按每节点五次位变化、一次链接首次访问和根启动设置，整个队列的次数上界和全局不动点正确性仍是开放证明。

### P4/P6 根覆盖规则

- 遇到上游 `workspaces-with-overrides`，提前实现[普通根规则和引用](Vnpm/Graph/Overrides.lean)。按[图可达性](Vnpm/Graph/Walk.lean)限定受影响的包，保留原始规格，检查直接依赖冲突。图差分现在同时检查原始及生效规格。[证明](Vnpm/Proofs/Overrides.lean)覆盖直接冲突错误、原规格与名称类别保留和访问队列去重。
- [162 组构图对照](scripts/check_graph.py) 覆盖直接和间接依赖、根与本地引用、缺失引用和不可达包。版本和父级限定、bundle 例外与冲突检测见下方 P6 覆盖规则。

### P4 虚拟树

- [加载器](Vnpm/Runtime/Virtual.lean) 读取根清单、锁和可变链接目标，[纯建图](Vnpm/Graph/Virtual.lean) 先建立普通节点再绑定链接。对比根声明和工作区决定恢复锁标志或重新计算，推导旧锁 bundle 清单。链接的版本随目标变化，包标识仍取创建时的清单。[证明](Vnpm/Proofs/Virtual.lean)覆盖缺锁拒绝、链接命中与缺失，以及恢复或重算标志不改变图。
- [294 组虚拟树对照](scripts/check_virtual.py) 包含固定提交全部 94 份 Arborist 锁文件、8 个来源和错误用例及 192 组声明变化。比较库存顺序、完整清单序列化、来源、边、标志、错误和加载前后文件快照。测试只导出数据文件。多层链接、异常路径和覆盖规则的限制仍在，未声称已覆盖所有上游 TAP 断言。

### P4 实际树扫描

- [文件系统加载](Vnpm/Runtime/Actual.lean) 探测嵌套和作用域安装目录、符号链接、未链接工作区及全局根。按位置去重，深度耗尽报告错误。缺失或损坏的包附带错误。[元数据合并](Vnpm/Graph/Actual.lean) 和[证明](Vnpm/Proofs/Actual.lean)保证版本或完整性冲突时不补充来源，已知来源和摘要不被覆盖，观测到的链接由位置差异决定。
- [125 组实际树对照](scripts/check_actual.py) 包括导出后含 `node_modules` 的 53 个 Arborist 顶层样本，以及 72 组错误、链接、锁元数据、工作区和全局安装。按位置排序消除上游并发读取顺序，保持包内字段、出边和错误顺序。断链诊断使用 POSIX 环境中的 `/usr/bin/readlink`。仍需处理隐藏锁快速路径、额外祖先目录、扩展与复杂根链接。

### P4 隐藏锁加载

- [隐藏锁建图](Vnpm/Graph/Cached.lean) 保留现场根节点，用有效的隐藏锁填充包和来源。只重置 extraneous 并从根再遍历一次，其他初始标志来自锁。全局模式和强制扫描禁用该路径。[证明](Vnpm/Proofs/Cached.lean)覆盖开关条件、数据来源拒绝和图结构保持。
- [124 组对照](scripts/check_installed.py) 复用全部 73 个时效与目录样本，还包含版本分歧、根声明冲突、强制扫描和标志继承。上游原始标志本身可能过时，测试验证读取规则，不能证明任意外部锁文件的内容真实。

### P4 祖先目录补查

- [扫描器](Vnpm/Runtime/Actual.lean) 为不在直接安装目录中的依赖查询中间层级，截止到最近公共祖先。为缺失的父目录建占位节点，仅加载命中的包和其依赖，保留链接策略的 `.store` 语义。最多观察 200,000 个节点，超过限制返回错误。[定理](Vnpm/Proofs/Ancestors.lean)刻画候选目录列表内的首次命中与完全缺失，路径解析本身仍依赖 POSIX 模型与系统观察。
- [96 组对照](scripts/check_ancestors.py) 覆盖内部、外部和 store 链接，最近版本遮蔽、可选边、相互引用与无关联包。实际树对照加入占位和 store 身份。缺少链接安装策略自动合成的工作区边、扩展执行与非 POSIX 场景。

### P4 安装列表

- [ls 和 ll](Vnpm/Commands/List.lean) 使用[广度优先遍历](Vnpm/Graph/Listing.lean)，支持实际树、仅锁模式、显式深度、工作区、规格筛选、全局和依赖类型选项。[输出](Vnpm/CLI/Listing.lean) 包括树形文本、JSON、路径、长格式、缺失与无效诊断和退出状态。[证明](Vnpm/Proofs/Listing.lean)约束展开条件、重复项、深度上限与必需及可选包缺失时的问题列表。
- [247 个 CLI 对照](scripts/check_ls.py) 覆盖空项目、损坏清单、循环、别名、共享包、彩色输出、版本冲突、覆盖规则及工作区。保留上游对多个缺失项只输出首个 required、路径筛选无结果返回 0、长文本遇到缺失项抛错的行为。完整扩展、devEngines、非 ASCII 排序和所有日志模式尚未验证。

### P2 浏览器选项回归

- `fund` 联调发现固定版本的 nopt 会把 `--no-browser --offline` 中的后一个词当成 browser 的操作数，再按布尔值转换。修复[命令行配置转换](Vnpm/Config/Validation.lean)，增加 14 组配置读取对照及[非命令行来源和显式布尔值保持定理](Vnpm/Proofs/Validation.lean)。涉及打开地址的测试使用隔离 PATH 和替身，不能仅靠参数顺序隔离外部进程。

### P4 资助信息

- [fund](Vnpm/Commands/Fund.lean) 从[实际依赖图](Vnpm/Graph/Funding.lean) 汇总资助方，按包名及版本去重，将无资助中间层的后代提升，文本合并相同网址。支持目录、最高已安装版本、工作区、`--which` 和 URL 输出。加入[来源策略](Vnpm/Registry/SourcePolicy.lean)，[证明](Vnpm/Proofs/Funding.lean)涉及去重、局部计数更新、选中项属于候选且满足协议检查，以及非根来源的许可条件。
- [342 组来源与 121 个 CLI 对照](scripts/check_fund.py) 包括无效数组、共享包、链接、受控浏览器参数和失败。浏览器只传递一个编码后参数，未支持任意 shell 命令字符串。URL 依赖现有解析子集，未证明完整 WHATWG 兼容。注册表回退和归档读取见 P5。

### P4 依赖反查

- [explain / why](Vnpm/Commands/Explain.lean) 在实际树中按包名、安装位置、路径和版本范围筛选。沿入边解释来源，显示覆盖、捆绑、工作区链接和错误。[证明](Vnpm/Proofs/Explain.lean) 包括筛选成员的充要条件、保留入边的充要条件、未缓存的回边仅返回清单摘要及缓存命中行为。
- [183 个 CLI 对照](scripts/check_explain.py) 包括上游多版本与多余包场景、循环、共享父节点、隐式工作区、全局路径、JSON 和彩色输出。共享入边用单线程 libuv 固定参考读取顺序，另有默认并发对照。目录注册顺序为近似，尚未覆盖所有并发顺序、错误对象、扩展字段及嵌套覆盖规则。

### P3/P4 版本范围关系

- [版本范围关系](Vnpm/SemVer/Relations.lean) 实现 `intersects`、`subset`、`gtr` 和 `ltr`。[定理](Vnpm/Proofs/Relations.lean) 刻画成功交集所需的两组比较器，证明越界与满足互斥、较强边界的判定不对称。
- [3,600 组对照](scripts/check_relations.py) 逐组检查包含和排除预发布版本两种模式。固定版本的 `intersects("*", "1.0.0-rc.0")` 与反向调用结果不同。未声明这些判定等价于数学集合运算。子句相等以已解析比较器列表判断，上游有解析缓存对象同一性特例。

### P4 本地依赖图选择器

- [解析器](Vnpm/Graph/Query/Parser.lean)、[清单属性与语义版本](Vnpm/Graph/Query/Match.lean) 和[图求值](Vnpm/Graph/Query/Evaluate.lean) 支持依赖类别、直接依赖、后代、兄弟、递归谓词、缺失项与路径等本地查询。[定理](Vnpm/Proofs/Selector.lean) 证明直接依赖选择的充要条件、兄弟选择排除左侧节点以及属性匹配的见证。
- [1,015 组对照](scripts/check_selectors.py) 将上游 `query-selector-all.js` 的 158 条本地选择器与 45 个补充输入分别应用到五组树和作用域，逐项比对有序位置、缺失项及错误。23 条注册表查询在 P5/P9 单独处理。未覆盖全部 CSS 转义、glob、深层嵌套及上游的所有模拟树。

### P4 查询输出

- [query](Vnpm/Commands/Query.lean) 使用强制实际扫描或指定锁文件，解析工作区作用域，比较预期结果数量。以[目标位置](Vnpm/Graph/Query/Response.lean) 去重，同一物理包优先输出普通安装位置。[定理](Vnpm/Proofs/QueryResponse.lean) 检查同目标替换、首次记录的索引、排序优先级和布尔预期的成功条件。
- [192 个 CLI 对照](scripts/check_query_cli.py) 覆盖循环、全局、链接存储、锁文件、错误、逐次警告和工作区。保留上游在填入 `from` 之前读取 `deduped` 的行为。树的构建和入边顺序继承 P4 限制。`:outdated` 见 P5，`:vuln` 遇到候选时暂报缺少注册表元数据，后续接入 P10。

### P4 软件物料清单

- [sbom](Vnpm/Commands/Sbom.lean) 按工作区及 omit 选择清单，生成 [CycloneDX 1.5](Vnpm/Graph/Sbom/CycloneDX.lean) 与 [SPDX 2.3](Vnpm/Graph/Sbom/Spdx.lean)。[证明](Vnpm/Proofs/Sbom.lean) 包括通过校验的节点无已识别依赖错误、必需缺失项及已解析的无效边会被检测、发出的依赖边目标已选中。
- [104 组 CLI 对照](scripts/check_sbom.py) 包含 73 份成功文档和 31 个错误场景。原始输出保留在 `.lake/build/sbom-raw/`，只在检查唯一的 UUID v4 及进程生存期内的 UTC 毫秒时间后替换两项，其余字节、退出码、文件状态都比较。运行时依赖系统时间、系统随机源和已加载的包元数据。摘要转码只用于展示，未经内容校验。未验证所有 SPDX 自定义许可、畸形清单异步错误以及外部 schema 合规性。
- P4 六个命令均有可执行路径。仍需跨阶段验证复杂覆盖、扩展、注册表查询、链接安装策略和异步注册顺序。

### P4 工作区原测复查

- [隔离入口](scripts/upstream.py) 新增 `workspace`，完整运行 config、libnpmversion、libnpmfund 和 arborist 共 80 个上游 TAP 文件。Arborist 的既有条件跳过 3 项。首次快照失败由主机缺少斯洛伐克语地区数据引起，补齐后复验通过。[复现记录](docs/UPSTREAM.md) 包括环境前提。计入上游基线，vnpm 仍由 Lean 与差分单独检验。

### P5 注册表版本选择

- [候选选择](Vnpm/Registry/Pick.lean) 实现默认标签、精确版本、范围、按发布时间回退、暂存与受限版本、弃用及引擎优先级、避让与严格避让。[证明](Vnpm/Proofs/Pick.lean) 覆盖范围候选符合时间和版本限制、分数最大且来源于输入、所有成功返回的清单都通过注册表文档的版本禁用规则。版本与输入键一致性及元数据可信度由调用方另行验证。
- [3,024 组清单选择和 618 组安装要求对照](scripts/check_pick.py) 比较成功清单全部字段及顺序、失败代码、消息和规格类型，以及引擎和平台布尔结果。时间仅覆盖 ISO 日期、秒、毫秒与数值时区，日期诊断使用隔离参考进程的 en-US、UTC。未验证任意 JS 日期输入、所有异常元数据、不同语言诊断和实际下载。

### P5 内容完整性

- [摘要规则](Vnpm/Integrity/Check.lean) 与 [OpenSSL 运行边界](Vnpm/Runtime/Digest.lean) 以原始字节为输入。用固定路径、枚举参数、无继承环境执行摘要命令，检查退出状态及摘要长度。新内容默认使用 SHA-512，引入 MD5、SHA-1 仅复核上游已有元数据。只支持已列举的六个算法。
- [证明](Vnpm/Proofs/Integrity.lean) 建立成功验收的充要条件、原始输入保留和摘要不符时无法返回 `Verified`。该类型携带优先级与匹配证据。测量实现、传入摘要的真实性、跨进程字节传输均属于信任边界。独立大小检查与缓存读取时的错误优先级留给相应调用方。
- [753 组 SSRI 差分](scripts/check_integrity.py) 包含二进制、空包、无效摘要、候选顺序、多算法、尺寸冲突和超出管道缓冲区的内容。验证时比较完整返回字节或错误，未将不完整或无法按此策略计算的结果作为已验收内容。

### P5 内容寻址缓存

- [索引规则](Vnpm/Cache/Index.lean)和[磁盘操作](Vnpm/Runtime/Cache.lean)支持 `index-v5`、`content-v2`、缓存目录标记、按摘要校验、暂存后重命名、加锁追加和删除记录。证明摘要不符的索引行无效、同键末行优先、删除生效、顺序重放与逆序查询一致，以及内容路径来自正确长度的摘要。
- [137 次操作](scripts/check_cache.py)比较原版 cacache 和 Lean 的返回、交叉读取及完整文件树，包含空内容、二进制、重写、无效行、篡改和缺失内容。另测通过符号链接逃逸时拒写。假设缓存父目录可信，路径检查后无并发替换。尚未证明多进程一致性和崩溃恢复，Windows 尚未验证。

### P5 缓存检索

- [命令](Vnpm/Commands/Cache.lean)实现 `cache ls` 的版本范围、公开仓库文件名匹配和私有仓库元数据解析，以及 `cache npx ls/info` 的键缩写、锁文件检查和链接展示。证明[筛选](Vnpm/Proofs/CacheSearch.lean)只返回索引中已有且命中条件的键，完整键优先，缩写不会指向缓存外的名称。
- [81 个 CLI 对照](scripts/check_cache_cli.py)使用原版 cacache 建立固定时间的缓存、缺失或畸形数据和 npx 虚拟树。按上游行为保留点号通配和常见正则语法错误。旧式包名中的分组、量词和非 ASCII 排序仍有差异，未覆盖所有畸形 `_npx` 字段。

### P5 缓存清理与校验

- [缓存维护](Vnpm/Runtime/CacheVerify.lean)支持 `cache clean/clear/rm`、`cache npx rm` 和 `cache verify/check`。遍历时拒绝内容路径的符号链接，重算摘要，清理无引用和损坏内容，压缩仍活动的桶，清空临时目录并记录最后校验时间。[证明](Vnpm/Proofs/CacheVerify.lean)刻画保留及损坏条件和文件、字节、索引的计数守恒。
- [58 个场景及一次连续校验](scripts/check_cache_verify.py)检查拒绝整库删除、强制删除、缩写、演练模式、共享内容、重复行、损坏和孤儿数据。原始动态值存于 `.lake/build/cache-raw/`，验证耗时、时间戳和删除行校验和后再比较。保留上游指定键清理会删除共享内容的行为，后续校验记录缺失。假设单写者、缓存目录上级可信、标准摘要与目录布局。尚未覆盖并发修改、硬链接权限保留和任意深度的畸形目录。

### P5 GET 请求与连通性

- [调度](Vnpm/Registry/Http.lean)按离线、优先使用缓存、优先联网和新鲜度选择响应。[证明](Vnpm/Proofs/Http.lean)涵盖计划和实际 `Client.get`，离线命中只返回缓存，未命中只返回 `ENOTCACHED`。证明传给 curl 的请求通过 URL 和请求头检查，拒绝含控制字符的值。系统 Node 提供版本和平台信息，[传输](Vnpm/Runtime/Http.lean)信任 `/usr/bin/curl` 及系统 TLS，禁用 curlrc 和继承环境，固定 HTTP(S) 与 HTTP/1.1，输入由管道传递，按状态重试。暂未覆盖完整代理、证书、重定向、凭据、流式处理、网络故障文案和高日志级别。
- [ping](Vnpm/Commands/Ping.lean)对照[仅监听回环地址的注册表](scripts/mock_registry.py)，[91 个 CLI 场景](scripts/check_ping.py)包含重试、压缩、认证挑战、JSON 和通知。比较请求次数、方法、目标、按小写字段名解析的头、请求体、退出码、输出与文件树。`.lake/build/ping-raw/` 保留原始输出，校验耗时字段落在子进程运行区间内、两处耗时一致后再替换。
- **已知兼容性差异**。此版 npm 在 `lib/utils/ping.js` 传入 `cache: false`，使 `ping --offline` 仍发 GET。vnpm 遵守 P5 离线承诺，拒绝发送并报告 `ENOTCACHED`。独立测试断言原版发送一次本机请求、vnpm 发送零次，未算入兼容数。

### P5 HTTP 响应缓存

- [元数据规则](Vnpm/Registry/ResponseCache.lean)和[请求流程](Vnpm/Runtime/Fetch.lean)接入 cacache，支持多种 Accept 表示、max-age、no-store、ETag、Last-Modified、304 继承、stale-if-error 和损坏内容失效。[证明](Vnpm/Proofs/ResponseCache.lean)覆盖 URL 匹配、所选请求头不含列明的敏感键、禁止重复入库、压缩后条目来源及允许回退的状态。
- [25 条序列](scripts/check_fetch.py)用原版 npm-registry-fetch、Lean 和两个交替读写方向做 258 步对照。逐次比较网络请求、结果和文件树，校验响应时间、写入时间、索引行校验和后替换动态值，原始行保留在 `.lake/build/fetch-raw/`。暂未复刻完整 Accept 权重、Expires、启发式有效期和并发写入。对可能按认证信息变化的响应保守处理，不保存这些请求头。

### P5 包元数据和 view

- [元数据请求](Vnpm/Runtime/Registry.lean)支持作用域地址、完整与精简的 Accept 头、精简格式返回 404 后回退完整格式。[view](Vnpm/Commands/View.lean)支持仓库包、项目默认名称、本地目录、别名、工作区 404 汇总和字段投影，区分空数组投影与缺失字段。有效版本列表按语义版本排序，查询结果按上游条目顺序返回。[证明](Vnpm/Proofs/View.lean)覆盖范围过滤、有效版本成员、撤回错误、空结果和单个数组形状。
- [48 个本地、218 个模拟注册表 CLI 对照](scripts/check_view.py)覆盖标签、范围、README、维护者、颜色、警告、锁定请求路径和磁盘缓存。另有 2,513 个字节格式及 160 个 UTC 相对时间边界值。尚未处理所有异常元数据和本地时区差异。归档源见下文，Git、认证及复杂重定向仍待接入。

### P5 注册表搜索

- [search](Vnpm/Commands/Search.lean)支持小写查询、表单编码、searchopts、排序权重、维护者和关键词过滤、ANSI 着色、文本、制表符和分块 JSON 格式。排除规则包含[可终止的正则子集](Vnpm/Data/Pattern.lean)。[证明](Vnpm/Proofs/Search.lean)给出非空词项、保留结果的充要条件、子序列性质和字面排除保证。
- [153 个模拟注册表、9 个离线 CLI 及 765 个正则对照](scripts/check_search.py)。原版流管道在分开发送 HTTP 头和正文时，异常输入偶尔只显示日志提示。两边短响应统一一次写出，保留全部字节断言，15 个相关场景另做 450 次重复验证。尚未实现通用流式 JSON 解析、畸形响应的所有中间状态、正则反向引用和前后查找等完整 ECMAScript 行为。

### P5 过期依赖与发布时间

- [outdated](Vnpm/Commands/Outdated.lean) 从实际树选择直接、递归、指定名称、全局或工作区依赖，保留缺失依赖和别名语义。用同一份元数据分别选择符合声明的版本与最新版本，输出表格、可解析行或按名称分组的 JSON。[证明](Vnpm/Proofs/Outdated.lean)约束比较结果、每条记录的来源与两个候选版本、排序保留全部记录及未匹配规则时的截止时间。
- [发布时间过滤](Vnpm/Registry/ReleasePolicy.lean)按配置来源处理 `before` 和 `min-release-age`，使用解析后的注册表名称匹配例外。存在时间限制时请求完整元数据。[174 个 CLI 对照](scripts/check_outdated.py)覆盖多来源配置、排除规则、三种格式、HTTP 错误、离线和缓存。日期接受 ISO 子集，未覆盖 JS Date 的全部宽松格式。请求顺序执行，未复刻 Promise.all 的竞态或全面实现 minimatch。

### P5 注册表清单和 fund 回退

- 安装树查不到指定包时，[fund](Vnpm/Commands/Fund.lean) 读取[注册表清单](Vnpm/Registry/Manifest.lean)。按别名指向的真实包及请求范围选版，保留 `_time`、`_from`、归档地址和摘要等字段。直接使用 pacote 语义的命令保留 `before`，不会自动套用 Arborist 的按包例外。清单解析失败按上游报告 `ENOFUND` 并保留注册表通知。
- [56 个清单和 86 个 CLI 差分](scripts/check_registry_manifest.py)对照规范化及原始 JSON 字段顺序、错误、缓存、浏览器参数和网络副作用。[证明](Vnpm/Proofs/RegistryManifest.lean)追踪选版成功的来源及失败传播，并约束显式完整性声明不回退至 SHA-1。读取摘要、签名和证明材料字段不表示已验证下载内容或签名。

### P5 查询可用更新

- [查询求值器](Vnpm/Graph/Query/Evaluate.lean)按需请求元数据，同一层按包名复用，嵌套查询单独缓存。根、私有和缺失占位节点不发请求。失败时保留注册表通知和警告顺序。[版本筛选](Vnpm/Graph/Query/Outdated.lean)支持 `any`、`major`、`minor`、`patch`、`in-range` 和 `out-of-range`。在 `queryContext` 保留版本和每条入边的候选信息。
- [证明](Vnpm/Proofs/QueryUpdates.lean)约束所有新版本的严格顺序、按入边划分的完备性和互斥性，以及生效截止时间下的已知发布时间上界。[190 个 CLI 差分](scripts/check_query_updates.py)包括空列表、错误、同名节点、嵌套、工作区、虚拟树和离线。工作区样本两边限制线程池和并发连接以固定原版顺序。多包并发错误顺序和复杂链接的登记次序仍待扩展。

### P5 归档读取

- [内存 tar 读取器](Vnpm/Archive/Tar.lean)检查 512 字节头、校验和、长度、块填充、PAX 记录与 GNU 长路径，剥离首层后只保留目录和常规文件。路径禁止空段、父目录、绝对路径、冒号、反斜线和 NUL，忽略链接。未向文件系统解包。[证明](Vnpm/Proofs/Archive.lean)检查已接受头的长度与校验、填充界限、首层移除以及路径分量约束。文件系统竞态和解压缩器仍在证明边界外。
- [gzip](Vnpm/Runtime/Archive.lean)只通过管道调用固定路径，清空环境，输入和解压输出各限 512 MiB。[41 个对照与 14 个拒绝测试](scripts/check_archive.py)覆盖 USTAR、GNU、PAX、中文名、二进制文件、截断、越界与清单规范化。额外测试解压输出超限、无效 PAX 和边界。尚未覆盖稀疏文件、其他压缩格式与所有 tar 容错规则。

### P5 本地文件、注册表和 URL 归档

- [下载计划](Vnpm/Registry/Download.lean)解析镜像、请求头和预期摘要。[传输](Vnpm/Runtime/Tarball.lean)先接收响应，再按最强受支持摘要校验后保存，区分 HTTP 索引与 `pacote:tarball:` 记录。直接 URL 受来源策略限制。支持 `cache add` 的本地归档、注册表、别名和 HTTP(S) 来源，归档 `fund`、`view` 复用内存清单。保留上游用原始文件规格筛选 `view` 版本时可能报告 `E404` 的行为。
- [证明](Vnpm/Proofs/Download.lean)约束有摘要时的接受证据、错配拒绝、所交付字节和测量值、请求完整性头与禁用镜像替换。无外部摘要时内容仅标为本机测量。摘要后端、I/O 和注册表信任仍在证明外。[271 个 CLI 对照和 75 步缓存互读](scripts/check_tarball.py)检查实际请求、错误重试、缓存文件内容和模式。离线重读不发请求。索引原文保留在 `.lake/build/tarball-raw`，只在验证记录校验和、时间窗口后替换时间和相应校验字段。
- 下载和解析仍在内存中完成。未知摘要算法或无法解析的非空声明会明确失败。缺清单、非法 JSON、非常规 tar 错误的临时路径、所有缓存损坏后的回退、Git 源、目录打包和并发冲突待补。未运行来源包脚本或写入安装树。

### P5 注册表认证和重定向

- [凭据解析](Vnpm/Registry/Credentials.lean)按主机与最长路径段匹配令牌、Basic 或用户名和编码密码，初始请求支持同来源注册表回退。针对启用的一次性密码设置 `npm-auth-type`。重定向逐跳解析相对路径，最多跟随 20 次。不把认证信息加到 URL、进程参数或缓存索引。
- [证明](Vnpm/Proofs/Credentials.lean)覆盖首项匹配、认证头的配置来源、跨来源过滤、转发所需的目标授权与次数界限。前提是 [URL 子集解析器](Vnpm/Registry/Address.lean) 和传输层对目标地址解释一致。尚未覆盖全部 WHATWG 规则、客户端证书和所有永久重定向缓存行为。
- [123 个 CLI 对照、3 个独立边界场景](scripts/check_credentials.py)均用本机服务器和虚构凭据。**已知差异**。原版按主机名过滤重定向的 Authorization，切换端口仍携带令牌，跨主机名仍带 npm-otp。vnpm 在协议、主机或有效端口变化时移除敏感头，跳出原认证目录时也要求目标路径能直接匹配相同凭据。三个场景逐一断言两套行为，不计入兼容数。

### P5 代理与证书

- [代理选择](Vnpm/Registry/Proxy.lean)按显式配置、环境与目的协议确定代理，并检查命令配置和连接时的环境排除列表。[证明](Vnpm/Proofs/Proxy.lean)覆盖逐段域名匹配、排除优先、显式覆盖和 HTTPS 不回退到 HTTP 代理。[288 个规则和 38 个 CLI 对照](scripts/check_proxy.py)分别断言初次代理选择和实际请求终点，记录本机源站及两个代理的完整请求。
- [传输层](Vnpm/Runtime/Http.lean)支持 `cafile`，按当前请求直接匹配的最近认证范围选择成对客户端证书和私钥。跨来源跳转后不再传给 curl。[证明](Vnpm/Proofs/Credentials.lean)约束证书选择必须来自 HTTPS 请求的路径键。[15 个 TLS 对照](scripts/check_tls.py)使用临时证书覆盖单向、双向、缺信任根和离线请求。信任 curl、操作系统与证书文件，未证明握手和代理实现。暂不支持 SOCKS、内联 CA、关闭证书校验、完整的证书错误诊断，尚未覆盖代理隧道。

### P5 行编辑和补丁格式

- [Myers 搜索](Vnpm/Diff/Edit.lean)逐轮扩展对角线，按原版规则处理相同长度的候选，保留行结束符。超过 400 万个前沿状态显式报错。[证明](Vnpm/Proofs/Diff.lean)覆盖切行与重组、成功编辑序列精确重建两份输入文本、每个保留行满足所选相等关系。未证明最短编辑距离或渲染后的补丁可逆。
- [渲染器](Vnpm/Diff/Format.lean)支持合并上下文、文件模式、名称、前缀、颜色和二进制扩展表。[2,026 组对照](scripts/check_diff.py)比较 `libnpmdiff` 的完整字符串结果。固定版本的 `format-diff.js` 未把 `diffText` 传给 `shouldPrintPatch`，保留这一行为。尚需接入文件选择、来源解析和命令，特殊控制符和负数上下文仍有边界。

### P5 归档过滤和文本解码

- [文件选择](Vnpm/Diff/Files.lean)先匹配原始成员名，再用已校验的相对路径建索引。普通文件按首次出现顺序输出，同名文件取最后内容和模式。支持前缀、反斜线、通配符、字符类和常见花括号展开。原成员名只参与筛选。跨目录 glob、隐藏文件及扩展分组尚未覆盖全部 minimatch 语义，极大花括号展开有上限。
- [证明](Vnpm/Proofs/DiffFiles.lean)覆盖选择必有来源且满足过滤条件、无筛选时选中所有普通文件，以及有效 UTF-8 的解码等价性。[212 组双归档、2,795 组字节对照](scripts/check_diff_files.py)逐项比较文件顺序、权限、内容和损坏字节的替换行为。

### P5 / P9 目录打包清单

- [忽略规则](Vnpm/Archive/Ignore.lean)和[清单选择](Vnpm/Archive/Packlist.lean)按路径层级处理默认排除、全局规则、`files` 有序包含和否定、嵌套忽略文件、必需入口与项目补丁。按扩展名、基本名、完整路径排序。[目录读取](Vnpm/Runtime/Packlist.lean)跳过内部符号链接，假设遍历期间目录稳定。深度上限 512。文件名含冒号或反斜线时报错。
- [证明](Vnpm/Proofs/Packlist.lean)覆盖排序只重排、所选文件均在输入清单且满足路径条件、根包排除已解析补丁、无 `.npmrc` 和 `.git` 路径分量。[323 个临时目录](scripts/check_packlist.py)逐项对照 Arborist 和 npm-packlist 的文件、顺序和警告。该对照关闭脚本和扩展执行，以便一起测试两种扩展文件的排除。默认扩展冲突在实际树读取单测另行跟踪。
- 尚需处理捆绑依赖、完整 glob 与区域排序、目录归档及脚本。严格排除 `.npmrc` 的边界可能与特殊清单将其声明为必需入口时的上游行为有差异。清单遍历会读取未选中子目录的忽略文件，不覆盖权限异常和并发替换。

### P4 / P8 项目扩展发现

- [选择](Vnpm/Graph/Extension.lean)和[非执行式检查](Vnpm/Runtime/Extension.lean)按来源和选项顺序处理 `ignore-extension`、`ignore-scripts`、`extension-file`。两个默认文件同时存在时报 `ENPMEXTENSIONDUP`，空文件报缺少导出。隐藏锁快速路径和只读虚拟树沿用独立流程。
- [证明](Vnpm/Proofs/Extension.lean)约束显式选择的规范化路径、后缀、默认文件互斥，以及 CLI 层最后设置 `--ignore-scripts` 时禁用。后续显式 `--no-ignore-extension` 可覆盖此前的隐式禁用。[76 个 CLI 对照](scripts/check_extension.py)比较错误、配置顺序和显式禁用。此检查本身只保证词法路径边界，遇到启用的非空模块会明确报 `ENOTSUP`，另有单测覆盖。P8 的项目入口额外核对真实路径并运行扩展，依赖来源和工具缓存仍采用非执行式检查。

### P5 / P9 可复现目录归档

- [tar 写入](Vnpm/Archive/Writer.lean)按 `package/` 前缀、固定日期、可移植权限、512 字节块和 PAX 元数据编码。交付前由 Lean 读回，[证明](Vnpm/Proofs/Writer.lean)覆盖成功输出的大小界限以及路径、字节、模式、类型和顺序重建。[清单处理](Vnpm/Archive/Pack.lean)去掉根 `patchedDependencies` 并保留缩进与换行，复现 pacote 过滤器匹配 bin 时去掉首段的行为。[证明](Vnpm/Proofs/Pack.lean)约束成员、权限和移除字段后其余字段来源。
- [运行时](Vnpm/Runtime/Pack.lean)依赖 Linux `/usr/bin/stat` 查询权限，固定的 Node 内置 zlib 程序做 9 级 gzip 压缩，系统 gzip 做解压校验。未继承 `NODE_OPTIONS`，尚未形式化压缩器及系统调用。目录遍历、文件读取和编码仍假定没有并发路径替换，暂不处理硬链接去重与完整 Unicode 截断。
- [66 个归档对照](scripts/check_writer.py)包含长路径、中文和非 BMP 字符、权限、换行、补丁、二进制、分批取模式和 245 层目录。与隔离的 pacote 逐字节比较完整 tgz 并检查源目录未改变。深目录独立分组，归档检查使用单独环境并行运行，结果纳入默认差分。针对深目录，忽略规则在完整匹配前先检查必要字面量，部分路径不做此优化。

### P5 diff 命令和目录来源

- [规划](Vnpm/Diff/Plan.lean)根据 0、1、2 个 `--diff`、本地清单、安装树和依赖范围选择来源。[证明](Vnpm/Proofs/DiffPlan.lean)覆盖默认比较、安装记录查找、显式规格保留和同包两个版本的补全。[命令](Vnpm/Commands/Diff.lean)支持工作区、归档、目录、已安装包和注册表。[目录处理](Vnpm/Runtime/Diff.lean)先读清单，再按解析后的地址取包。已安装包跳过 prepare 和 packlist，使用逐层的文件次序。另复现固定版本 `cache add` 对目录来源缺少 Arborist 构造器时的报错。
- [318 个 CLI 场景](scripts/check_diff_cli.py)比较参数、工作区、补丁、错误、请求、缓存和文件。归档索引只在验证时间窗口和校验和后对时间字段作替换，保留原文在 `.lake/build/diff_cli-raw`。补丁数据对照增至 2,066 组，包含负数上下文。安装树查找失败时按上游回退，未覆盖竞态、复杂工作区、所有路径和特殊错误组合。Git 来源、捆绑依赖、未禁用的目录 prepare 尚未实现。
- **已知差异**。原版 `libnpmdiff` 直接重新取注册表返回的 tarball 地址，不带摘要校验。vnpm 对注册表声明的摘要做本地检查，HTTP 缓存沿用远程来源的存储算法。3 组错误摘要单独断言原版给出补丁、vnpm 重试后返回 `EINTEGRITY` 且未写入缓存。未计入兼容数。

### P5 doctor 与回归复查

- [检查定义](Vnpm/Doctor/Checks.lean)与[命令](Vnpm/Commands/Doctor.lean)依次检查连通性、两个版本、注册表、Git 和 PATH、五种权限及缓存校验。失败时收集后续结果，保留 JSON、静默和颜色模式。无参数或选中 `cache` 才会修复缓存。[权限适配](Vnpm/Runtime/Doctor.lean)只借用 Node 内置文件系统查询所有者、访问位和目录项，在 Lean 中按层遍历，不跟随目录链接。深度上限 512，超限报告失败。
- [定理](Vnpm/Proofs/Doctor.lean)覆盖选择条件、未请求时不修复、汇总成功的充要条件、推荐版本的来源、权限检查的接受条件和 Node 版本查询的配置白名单。[数据与 CLI 对照](scripts/check_doctor.py)包含 804 组版本及检查选择、93 个分组、45 个注册表、18 个缓存场景。[21 个 HTTPS 场景](scripts/check_doctor_tls.py)用本地 CONNECT 终端模拟固定的 Node 域名，核对隧道、请求头、输出和文件。仅放行临时测试端口，另测离线版本查询零连接。校验时间只在通过进程时间窗口检查后替换，原始记录在 `.lake/build/doctor-raw`。
- 缺失 Git 时原版警告带 JS 调用栈，vnpm 保留诊断但没有该栈，单独断言并排除在匹配数外。继承 `ping` 离线策略差异。Windows 仅对照分组选择，未验证真实权限和终端。动态进度、详细日志、异常版本字段、并发变更和代理故障仍待补齐。
- 在独立副本运行 `python3 scripts/upstream.py workspace libnpmdiff libnpmsearch libnpmpack`，上游 TAP 分别通过 5、1、1 个文件，覆盖率四项均为 100%。这些数据只描述原版。

### P5 / P9 捆绑依赖

- [选择算法](Vnpm/Archive/Bundles.lean)从根包的显式声明出发，在实际图上跟随链接、普通依赖和可选依赖。排除缺失、开发和 peer 边。被提升的包使用实际安装位置，环与共享目标复用访问集。[文件收集](Vnpm/Runtime/Bundles.lean)区分普通包和链接的忽略规则，合并后按整个归档排序。[定理](Vnpm/Proofs/Bundles.lean)证明所选包具有来自可达源的合格入边，以及源目录和成员路径的检查条件。
- [36 组完整 tgz 字节与 36 组 CLI 对照](scripts/check_bundles.py)覆盖布尔值、对象、旧键名、循环、可选包、工作区、文件白名单和补丁。所有目录读取依赖检查到读取期间文件树不变。为防止带入项目外文件，vnpm 拒绝打包指向项目外的依赖链接，单独检查拒绝路径和源目录未变，不计入兼容数。实际树扫描仍可能读取链接目标的包元数据。

### P5 本地 Git 来源与终端控制字符

- [规格](Vnpm/Package/GitSource.lean)识别显式 `git+file:///` URL、分支、标签、提交、相对引用、版本范围及 `path:` 子目录。[运行时](Vnpm/Runtime/GitSource.lean)保留 `allow-git`（默认 `none`），使用本机 `/usr/bin/git` 的只读对象命令，禁用远端协议，不创建工作树。清单只取一个 blob，打包时检查批量长度、对象 ID 和类型，沿用文件清单和 tar 写入器。[证明](Vnpm/Proofs/GitSource.lean)覆盖本地绝对路径、子目录、引用参数、固定提交匹配和批量读取的头部、长度、分隔符。
- [对照](scripts/check_git_source.py)包括 144 组引用、129 个 CLI 和 9 个直接调用 `libnpmdiff` 的场景。临时 Git 源保留未提交改动及未跟踪文件，全套运行前后比较源目录、引用、索引和对象库。只放行本地文件协议，进程禁止 TCP 连接。对照 `view`、`fund`、`cache add`（原版缺 Arborist 构造函数）和 `diff`，保留退出码、原始输出、缓存内容和索引。未命中引用时按原版 checkout 诊断格式报告，vnpm 实际只执行只读解析。
- **已知差异**。上述 9 个成功的 Git 比较场景另跑原版 CLI。上游显式退出时可能留下尚未清理完的 `_cacache/tmp/git-clone*`，20 次复跑的残留文件数不固定。逐个核对完整差集，单独保存残留路径、类型和内容到 `.lake/build/git-source-raw/*-npm/leftovers.json`。强制 vnpm 没有残留，不计为 CLI 等价。直接调用原版库待事件循环自然结束时，完整文件树与补丁均一致。
- [终端输出](Vnpm/CLI/Display.lean)在命令返回时转义非 SGR 控制字符，规范 CRLF。319 组字符串对照，包括 Git 补丁中的 NUL。[证明](Vnpm/Proofs/Control.lean)约束可直接保留的控制字符、转义后的可打印范围和普通字符串的处理。子进程继承的标准流不经过此转换。
- 依赖本机 Git 对象库和工具正确性。远端与子模块读取见后续两节。暂不支持检出过滤器。无准备步骤的捆绑依赖与目录型 bin 见后续补充。拒绝无法处理的子模块及超过 512 MiB 的批量对象。缺失清单的随机克隆路径、异常文件名及复杂引用仍待核对。

### P5 远程 Git 读取

- [地址与引用](Vnpm/Package/GitRemote.lean)识别无用户信息的显式 `git://`、`git+http://` 和 `git+https://`。仍先检查 allow-git，默认拒绝。首次读取用 `ls-remote` 获取引用，解析附注标签和版本范围，固定已公布的提交 ID。客户端缓存至多 100 份引用列表，每份有效期五分钟。读取表达式和短哈希仍依赖对象库解析。
- [传输](Vnpm/Runtime/GitRemote.lean)在独立临时目录调用系统 Git，仅放行指定协议。禁用交互、继承的 Git 配置、钩子、客户端重定向和自动递归，在裸镜像上复用本地读取流程。信任 Git、TLS 库、系统 CA 或指定 cafile 和超时工具。明文 Git 与 HTTP 无服务器身份保证。512 MiB 对象读取限制不约束镜像占用或服务端引用列表大小。仅接收受限的 ASCII 路径，尚未实现代理、SSH、凭据、托管站点快捷方式和完整网络错误格式。
- [十一条定理](Vnpm/Proofs/GitRemote.lean)检查实际参数中的 URL、离线拒绝、本地路径、已固定 ID 和缓存的有效期、最新值与长度。外部 Git 对象的一致性依赖 Git 自身的校验。
- [三种传输](scripts/git_fixture.py)仅在回环地址提供只读上传服务，TLS 使用临时身份，两个客户端只能连接到夹具端口。[249 组命令](scripts/check_git_remote.py)核对退出码、双流、源仓库、缓存、压缩包、安装文件、Git 会话和 HTTP 查询、列举、下载阶段的顺序。Git 协议载荷和头字段不要求字节相同，两边的原始请求记录保留在 `.lake/build/git-source-raw/`。正常退出中每项缓存仅按原有规则核验和替换索引时钟。一次完整运行有 239 项直接一致，10 项只差原版退出时残留的临时克隆，数量随调度变化。每个成功安装和打包还要用[额外的原版进程](scripts/git_drain.cjs)等待事件循环自然结束，再严格比较完整文件树。
- 独立检查 24 个边界。原版 `view --offline` 仍取远程仓库，vnpm 返回 `ENOTCACHED` 且不连接。拒绝凭据、查询参数、含歧义的编码、改写目标的环境设置、HTTP 跳转和不受信任证书，最后一项在 `--no-strict-ssl` 下也生效。

### P5 Git 子模块

- [配置与来源](Vnpm/Package/GitModule.lean)仅解析当前提交的 `.gitmodules`，用 Git 读取配置时禁用 include。子模块必须有唯一的路径、地址和 gitlink。远程子模块限定相同协议、主机与端口，允许同源绝对地址和相对路径。本地模块需在首个源仓库的父目录内，父目录不得为文件系统根。要求规范路径、独立 Git 对象库和普通配置文件，不支持间接指向其他对象库的本地工作树。
- [树遍历](Vnpm/Runtime/GitSource.lean)按父提交中的 gitlink ID 验证子提交。普通对象以[模块挂载路径](Vnpm/Archive/GitModules.lean)参加清单读取、过滤和归档。即使仅取元数据，也会检查所有模块。深度最多 12 层，累计 128 个子模块，共用 512 MiB 批量对象与配置读取预算，每份子配置上限 1 MiB。未模拟自定义更新命令或检出过滤器，不读取源码工作树中的未提交改动。文件系统边界仍假设读取期间路径稳定、本地 Git 仓库管理数据可信。
- [七条定理](Vnpm/Proofs/GitModules.lean)覆盖同源、本地路径限制、准确的 gitlink 与配置选择、条目筛选和额度。[144 组差分](scripts/check_git_modules.py)使用本地、Git、HTTP、HTTPS 初始仓库，两层嵌套固定版本，覆盖未初始化的工作树、不同子目录和旧标签。一次运行中 81 项直接一致，另 63 项仅有原版正常退出时未清理完的临时克隆。原版额外等待 I/O 后所有文件树均相同。20 项独立检查包括链接、替代对象库、超限、失效提交、重复设置和跨源请求。

### P5 / P8 Git 准备脚本

- [授权计划](Vnpm/Lifecycle/GitPrepare.lean)按固定后的 Git 地址检查外层项目的授权。命令行中的 Git 授权不覆盖清单里的显式拒绝。与目录来源一致，`--ignore-scripts` 优先，`--dangerously-allow-all-scripts` 会绕开授权检查。只有授权通过后，才允许临时目录内执行代码。准备权限来自源地址，临时包的名称、版本、脚本和授权字段均不能用来授予该权限。
- [准备流程](Vnpm/Runtime/GitPrepare.lean)把已读取的普通文件放到独占缓存临时目录。使用同一安装目录内的原生 vnpm 调用 `install --force`，固定非全局、不保存、不审计、实际安装 dev、peer 和 optional 依赖。继承离线参数和截止时间。若 `_PACOTE_NO_PREPARE_` 已有同一解析地址就不再递归安装，最多 32 层。随后目录打包器按刷新后的文档再次执行 prepare，外层 pack 默认前台。脚本失败传回原状态并清理临时目录。依赖显式授权脚本的可信性，未提供进程沙箱，不模拟 `.git` 工作树、检出过滤器或文件链接。
- [八条定理](Vnpm/Proofs/GitPrepare.lean)覆盖拒绝、授权条件、跳过、递归链、子进程参数与离线。[140 项检查](scripts/check_git_prepare.py)含受控脚本、四种来源、临时工具、内部开发依赖、退出码和归档。一次运行有 68 项直接匹配，54 项仅有原版退出时清理残留。对比失败的诊断时核对实际启动程序、随机目录的父路径和格式，保留原始流后只代换程序名称与随机部分。安装时间沿用区间校验。
- **18 项授权差异**。上游 Git 准备有时仍会执行未授权或已拒绝的脚本，甚至在随后提示阻止时也可能已执行。vnpm 不执行，分别与原始 CLI 的阻止提示、`--ignore-scripts` 的完整文件树对照。另检查对照脚本确实执行且原仓库未变，不计作兼容通过。

### P5 Git 目录型 bin 和捆绑依赖

- [目录索引](Vnpm/Archive/GitBins.lean)只查看所选提交及子模块中可见的相对路径，按上游 glob 顺序折叠同名项。保留 `directories.bin` 尾斜杠对清单字段的影响，文件查找独立使用规范路径。目录可建立命令链接，仅普通文件参与首行和权限修复。不处理隐藏路径、越界路径及任意符号链接目标。
- `bundleDependencies` 或 `bundledDependencies` 声明的依赖可通过受控临时目录收集，包含传递依赖、过滤和 bin 文件。无准备步骤或忽略脚本时不执行嵌套安装。[四条定理](Vnpm/Proofs/GitBins.lean)覆盖显式字段优先、相对路径、隐藏项和子项去重。
- [101 项差分](scripts/check_git_bins.py)覆盖清单、打包、安装、嵌套路径、同名文件、链接和忽略脚本。一次运行中 95 项直接一致，另 6 项原版有临时克隆残留，完成清理后全部匹配。另复查命令链接 136 项、重复操作 27 步和拒绝 6 项不安全目标。

### P5 公开托管 Git

- [来源与保存](Vnpm/Package/GitHosted.lean)区分 GitHub、GitLab、Gist、Bitbucket、SourceHut 的快捷名、原始 HTTPS 形式、锁文件中的 SSH/HTTPS 身份和实际读取路径。读取使用无凭据 HTTPS，检查提供方、域名、项目和展开后的完整地址。SourceHut 的 `https` 是托管地址，但写入的 `git+https` 再解析时是普通 Git 地址。
- [固定归档](Vnpm/Archive/GitArchive.lean)仅接受通过远端检查且指定 40 或 64 位小写十六进制提交的来源。[下载](Vnpm/Runtime/GitArchive.lean)使用原 HTTP 缓存和离线判定，不附加注册表凭据、证书、代理或跟随重定向。404 和非归档响应回到原仓库读取，路径不安全或超限则拒绝。固定来源的 `view`、`cache add` 保留 pacote 缺少 Arborist 构造器的失败行为。
- 托管平台提供的归档依赖 HTTPS 和提供方正确性，不从 tar 数据重建 Git 提交。提交 ID 不能充当该 tar 的 SRI。上游诊断中的“跳过 Git 完整性检查”仅适用于取回原始数据这一层。若锁文件或清单给出了重打包结果的摘要，vnpm 会在写入包缓存、提取和交付前核对它。**2 项差异**。模拟前两次为 1.2.0、第三次换成 1.0.0，原版成功打包和安装了替换内容，vnpm 均拒绝并保持项目不变。没有独立摘要的首次读取不能发现提供方持续返回错误内容。私有仓库、SSH 凭据、远端重定向和需在固定提交的清单探测时执行准备脚本的项目仍待复核。
- [7 条身份定理](Vnpm/Proofs/GitHosted.lean)和 [4 条归档定理](Vnpm/Proofs/GitArchive.lean)覆盖地址、凭据、引用、目录范围及模式，重打包沿用 [capture 的完整性证明](Vnpm/Proofs/Download.lean)。[差分](scripts/check_git_hosted.py)在临时 user/mount/net 命名空间内用私有 TLS 端点、Git HTTP 后端及合成归档检查。162 项字段一致。315 项 CLI 一次运行 282 项直接一致，15 项有原版临时克隆残留，等待清理后文件树一致。另 18 项版本无匹配，原版重试 SSH 被测试环境拦截，vnpm 保留 `ETARGET`。额外 10 项检查包括替换、越界、重定向、令牌隔离和离线失败。未连接实际托管平台。

### P6 依赖关系和放置判定

- [关系](Vnpm/Resolver/Relations.lean)实现最近可嵌套位置、内容优先级、`gatherDepSet`、peer 入口集合、替换与去重条件。[证明](Vnpm/Proofs/ResolverRelations.lean)给出第一个可嵌套位置、内容摘要优先级、剔除外部引用后集合的封闭性和最大性、替换时对未豁免外部入边的保护。每轮收缩的列表长度严格下降。
- [CanPlaceDep](Vnpm/Resolver/CanPlace.lean)在当前图和候选 peer 图上计算 OK、KEEP、REPLACE、CONFLICT，追踪自身状态和每个子判断。覆盖版本优先级、显式请求、优先去重、冲突遮挡、重叠 peer、环和审计降级。[证明](Vnpm/Proofs/CanPlace.lean)覆盖冲突列表精确性、peer 位置禁令、遮挡见证和错误候选。审计和覆盖规则等价性是策略输入。
- [对照](scripts/check_placement.py)在固定提交导出副本中复用 `test/can-place-dep.js` 全部 50 组声明式数据，检查原有预期、完整子判断及冲突列表。另比较 2,592 组组合条件及 632 张图的节点对、依赖集合、入口和去重判断。JS 构造器参数校验和 TAP 快照继续由原版套件单独验证。此步只判断位置，改变图、组装候选集和最终约束检查另行跟踪。

### P6 放置和改写依赖树

- [PlaceDep](Vnpm/Resolver/Place.lean)按 hoisted、shallow 或 nested 查找位置，保存所有判断、最终选择、子放置、警告和冲突边。显式请求、更新名、审计标记可触发重试。失败返回类型不携带中间树。组内递归以候选图的节点数为上界，用尽时明确报错。
- [改写](Vnpm/Resolver/Mutation.lean)在内存中插入、替换和去重，回收失去引用的依赖及可下移的 peer 集合，保留需要重算的来源节点。已被去重的包仍能用自身路径检查 peer。[证明](Vnpm/Proofs/Place.lean)覆盖保留节点的祖先条件、根保护、最高成功位置、严格模式失败充要条件、自身放置的限制、显式请求和冲突记录。
- [差分](scripts/check_place.py)复用固定版本 64 组声明和 11 次强制、兼容模式重试，执行原有回调断言并校验冲突后原树未变。另比较 1,944 组策略和版本组合。对照所有位置、版本、链接、边及冲突标记、放置检查、重算节点、警告与失败的核心字段。诊断详情、只改大小写的替换、复杂链接迁移和多层覆盖仍需补齐。

### P6 覆盖规则与作用域

- [OverrideSet](Vnpm/Graph/OverrideSet.lean)用规则键路径表示同一份根清单内的作用域。实现就近优先、版本相交、别名和 Git 范围匹配、上下级与同级合并、公共祖先和语义冲突。[传播](Vnpm/Graph/Overrides.lean)重新计算入边上下文，区分链接上可达的适用规则、传递冲突和覆盖标记，保留选择器之外仍符合原范围的候选。依赖包的捆绑内容按原范围校验。
- [规则证明](Vnpm/Proofs/OverrideSet.lean)包括公共祖先归属、子级优先、无法合并的充要条件、互斥版本见证和通配规则。[边证明](Vnpm/Proofs/Overrides.lean)覆盖冲突后保留已有作用域、捆绑例外和选择性替换的充要条件。
- [对照](scripts/check_override_sets.py)包含 292 组规则、364 张图的完整边、484 张图的作用域和标志（含 120 组链接），以及 108 组 `ls`、`query`、`explain` 进程输出。仍需核对畸形规则的异常文本、复杂环上动态移除再绑定的顺序和不同根之间规则的比较。上下文迭代不收敛会显式返回错误。

### P6 需要解析的依赖和结果校验

- [判定](Vnpm/Resolver/Requirements.lean)区分缺失、无效、显式请求与更新，排除捆绑包和已记录的加载失败。实现深度、顶层、omit、向上查找可选边界再排除外部用户的 `optionalSet`，以及加载、引擎和平台失败的分支处理。强制安装仍按目标平台检查可选包。[证明](Vnpm/Proofs/Requirements.lean)覆盖可选 peer 条件、失败不重试、工作区、忽略范围和平台拒绝。
- [校验器](Vnpm/Resolver/Verify.lean)重新检查图中每个清单声明的最近解析结果、绑定边、错误状态和实际规格。非强制边可列出豁免原因。成功值携带检查通过的证据。[证明](Vnpm/Proofs/Verify.lean)给出每个生效声明的边和目标节点见证、规格满足性及失败反例。前提是输入图、标记、冲突记录和策略反映了运行时状态。尚未证明图生成完备或必能找到解。
- [596 组图](scripts/check_requirements.py)对照上游 `optionalSet`、深度、顶层和六种省略组合。[单测](Tests/Requirements.lean)另查共享依赖、过时的边状态、豁免计数和缺失依赖反例。目标图构建完成后接入成功出口，安装前还须验证文件系统状态。

### P6 目标图构建

- [候选](Vnpm/Resolver/Candidate.lean)隔离清单读取，以实际来源构造虚拟根和加载失败节点。[peer 集合](Vnpm/Resolver/Peers.lean)处理可选 peer、现有包提升、二次取版本、父级约束、替换和冲突。单组最多展开 256 层，超限返回 `ERESOLVELIMIT`。
- [主队列](Vnpm/Resolver/Ideal.lean)按深度和路径排序，按名称放置同批请求，追踪失效入边、待重算节点和链接。计算标记，处理过期包、可选分支、引擎及目标平台，最后运行 `Verify.check`。默认最多 100,000 次访问。失败保留已经发出的警告。每个成功返回值均含[实际生效依赖满足性证明](Vnpm/Proofs/Ideal.lean)，证明还涉及冲突、重排、错误保留和最终检查使用的策略及标记。
- [892 组离线对照](scripts/check_ideal.py)在禁止外部 TCP 连接的临时副本调用原版 `buildIdealTree`，以相同清单替换 `pacote.manifest`。含 16 个上游项目各 6 组配置，其中 `override-peer` 仅提供本地清单，测试为两侧构造单版本包文档。比较节点、位置、摘要、依赖边、链接、冲突、惰性标记、依赖类型、警告和失败要点。[单测](Tests/Ideal.lean)另检验超限、失败和重复解析稳定性。
- 当前证据针对给定清单的解析结果。网络、预取缓存、初始锁和已有树、工作区、用户增删改、安装副作用以及完整错误解释另行核对。

### P6 用户请求与清单编辑

- [依赖编辑](Vnpm/Package/Dependencies.lean)处理保存类型、移除冲突字段、开发和 peer 依赖共存、可选依赖兼容字段、bundle 排序、警告、删除和保存范围。[请求准备](Vnpm/Resolver/Requests.lean)校验更新和删除参数，解析标签并按目标清单生成内存变更及显式边。需要等待清单或真实路径的请求排在同步请求之后，同批异步请求仍按输入顺序处理。
- [编辑证明](Vnpm/Proofs/Dependencies.lean)覆盖删除、字段隔离、设置、星号保留和不扩大受限范围。[请求证明](Vnpm/Proofs/Requests.lean)校验包名、标签对应清单版本和变更条件。
- [960 组清单及 360 组范围对照](scripts/check_dependencies.py)，另有 192 组完整目标图增删和更新，连同先前 892 组都逐节点核对六类清单字段的序列化结果。保存到磁盘、异步完成顺序、路径规范化和更新旧锁仍需衔接。

### P6 磁盘起始树与工作区请求

- [起点](Vnpm/Runtime/IdealInput.lean)区分空图、实际安装树和虚拟树。全量更新时重置，禁用锁文件时仍要检查普通文件是否存在。[旧锁](Vnpm/Resolver/Inflate.lean)补取包清单，失败保留原包和警告。[运行入口](Vnpm/Runtime/Resolve.lean)保留初始图、按工作区修改的请求及通过校验的目标。[证明](Vnpm/Proofs/IdealInput.lean)覆盖来源条件、现代整数版本的补取流程不调用读取器、旧锁本地路径和新建链接的清单来源。
- [828 个隔离目录](scripts/check_ideal_disk.py)分别运行原版与 Lean，前后核对输入树快照，清单提供器仍使用受控数据。800 个结果一致。已有安装树 108 个、现代锁 180 个、禁用锁 180 个、旧锁 174 个、工作区放置 90 个、选择成员 48 个、目录依赖 20 个。
- 另有 28 个差异单独断言。旧锁补取后原版 18 次保留 MISSING 或 INVALID，vnpm 会修复再校验。4 个项目内部 `file:./local` 配合 `installLinks` 的原版结果包含 INVALID 强制边，vnpm 返回 `EINVALIDTREE`。6 个工作区同名版本冲突的原版运行在 400 次放置时由测试观察器停止，并检查最后 100 次在根交替放置两个版本。无观察器的组合测试曾在 100 秒后超时。vnpm 测试使用 400 步限额并检查 `ERESOLVELIMIT`。三类都不计作等价通过。

### P6 用实际清单构建目标图

- [配置](Vnpm/Install/Options.lean)汇集安装策略、保存、请求、平台、工作区和锁选项。[读取器](Vnpm/Runtime/Manifests.lean)区分直接添加和依赖解析，处理注册表、别名、目录、tarball 及本地 Git。对同批预取使用同一份内存缓存快照，按顺序请求，失败后真正需要该包时重试。警告和失败细节与图分开保存。远程 no-store 归档未在目标节点声明的摘要保留在本地记录中，供 P7 再检验。
- [证明](Vnpm/Proofs/Manifests.lean)涉及权限检查先于缓存复用、非豁免目标的截止时间、全局策略及 update 的保存条件。错误中的时间按系统时区数据库转换，缺少规则时退回 UTC。日期格式限于 en-US。
- [89 组完整读取](scripts/check_solve.py)使用未替换的 pacote，比较树、错误、警告、文件、请求顺序及全部头部。限制连接到回环测试端口，缓存时间和对应校验值经验证后单独处理。另有 2 组人为给不同版本提供同一摘要，原版保留无效强制边，vnpm 返回 `EINVALIDTREE`。当前测试未覆盖同时下载的竞态和缓存淘汰。后续需核查符号链接参数的真实路径、本地 Git 的完整错误信息和实际安装副作用。

### P6 根清单的声明式扩展

- [规则](Vnpm/Package/Extensions.lean)解析名称和版本范围，拒绝非法字段、删除、重叠和悬空 peer 元数据。普通依赖只补缺，peer 按名称替换，peer 元数据逐项合并。规范化按 UTF-16 排序，摘要由 P5 的 SHA-512 接口生成。[重算](Vnpm/Resolver/ExtensionRules.lean)识别过期锁记录，初始图保留供 ci 比较。解析候选时先复制再扩展并保留来源，工作区收到单独警告。
- [证明](Vnpm/Proofs/Extensions.lean)包括选择器唯一性、不得覆盖普通依赖、其他字段不变、元数据保留、过期节点范围和相同摘要下的图保持性。摘要碰撞、系统摘要实现和非法数值的 JS 格式不在证明范围内。
- [197 组数据](scripts/check_package_extensions.py)比较规范化文本、摘要、选择器及每组 63 个候选的命中、变更和错误（规则本身无效时只比较构造错误）。另用未替换的 pacote 对照 63 组目标图，含别名、规则变化、旧记录移除、工作区和错误。可执行的 `.npm-extension` 单独跟踪至 P8。

### P6 patchedDependencies 解析

- [解析](Vnpm/Resolver/Patches.lean)对安装名按确切版本、范围子集、无版本的优先级匹配。校验根归属和入边来源，识别移除及卸载后应当删除的条目。按路径复用[读入的补丁](Vnpm/Runtime/Patches.lean)，保存原始字节及 SHA-512 完整性，独立于已验证的依赖声明。每个文件限 64 MiB。实际应用和回滚在 P7 跟踪。
- [证明](Vnpm/Proofs/Patches.lean)覆盖确切匹配、无范围回退、相对路径约束、未使用错误和仅删除显式卸载包的孤立规则。文件系统并发变化和摘要工具在信任边界内。
- [672 组规则和 46 个目标图](scripts/check_patched_dependencies.py)包括作用域包、交叉范围、别名、版本不符、共享补丁、旧锁、卸载和各类错误。另有一例在隔离目录中通过符号链接将路径指向项目外的受控文件，原版读取并记录摘要，vnpm 二次检查实际路径并报 `EPATCHUNSAFE`。原版读取与拒绝结果独立断言。

### P6 Yarn v1 解析与固定请求

- [解析器](Vnpm/Lockfile/Yarn.lean)保留同组规格、嵌套字段、解析出错前的条目和 UTF-16 位置，按上游排序规则输出。加载了 npm 锁时不改请求。其余情况下在[目标图取包](Vnpm/Runtime/Resolve.lean)时使用 Yarn 的确切版本、别名或来源，并重新检查来源权限。已有安装树补填及按新树写回留到 P7。
- [摘要合并](Vnpm/Integrity/Recorded.lean)保留锁中已有算法的值，仅追加新的算法。[定理](Vnpm/Proofs/Yarn.lean)约束 npm 优先、未命中、缺少地址、非注册表来源、摘要等价的见证和旧摘要不变性。带摘要的本地及远程归档先校验再入缓存。
- [204 组解析与输出](scripts/check_yarn.py)包括两份原始 Yarn 锁及错误位置。另有 44 组真实取包对照，包含锁冲突、别名、SHA-1、SHA-512 和校验失败。两例无法识别摘要的上游继续读取行为与 vnpm 提前报 `EINTEGRITY`、无请求、无内容缓存的结果单独断言。

### P6 全局目标图

- [全局模式](Vnpm/Runtime/Global.lean)不读项目清单和锁，添加、删除和全量更新从合成根起步，具名更新保留已有顶层包。跳过隐藏及已退役目录，链接按所在父目录解析为绝对的 `file:` 规格。读链接使用固定的 `/usr/bin/readlink`，只以参数方式传递路径。普通路径、作用域和链接按组保留扫描顺序，任意并发下的插入顺序仍可能有差异。
- [定理](Vnpm/Proofs/Global.lean)限制合法全局请求、具名过滤、隐藏项和显式更新边。对照 [84 个受控磁盘项目](scripts/check_global.py)，共 69 个成功目标图和 15 个取包或输入错误，覆盖空目录、浅层布局、嵌套、作用域、链接、全局 peer、无效的项目锁和未安装的具名请求。该组采用单个 libuv 文件工作线程以固定原版插入顺序，按原序比较依赖字段和边，校验输入目录不变。
- P6 的可运行解析路径已接入后续计划输入。解析器仍受显式资源上限约束，尚未穷尽冲突语料、深层链接、捆绑清单及 linked 布局等组合。完整重写与全输入等价仍是开放目标。

### P7 ci 前置校验

- 阶段切换时用隔离基线重新运行 `python3 scripts/upstream.py workspace arborist`，60 个原版 TAP 文件通过，保留 3 个原有跳过项，四项统计覆盖率均为 100%。报告中的 MockHttpSocket 监听器告警未屏蔽。该结果仅用于核对上游环境。
- [校验器](Vnpm/Install/Ci.lean)比较目标与虚拟库存中的位置、版本、补丁、声明式扩展摘要和来源。即使忽略脚本，[扩展摘要](Vnpm/Runtime/ExtensionHash.lean)仍区分 mjs 和 cjs 并哈希原始字节，不执行模块。拒绝解析到项目外的文件与超过 64 MiB 的文件。系统路径解析、读取期间的文件稳定性与摘要计算属外部假设。
- [证明](Vnpm/Proofs/Ci.lean)说明无库存错误的充要条件，校验失败不会返回清理列表，预演的列表为空，ci 配置要求读锁、禁止保存及模块执行。实际删除动作及 CLI 接线单独验证。[对照](scripts/check_ci.py)保留 506 组错误列表和 80 组扩展发现及摘要，检查测试项目未变。

### P7 安装差异计划

- [比较](Vnpm/Install/Identity.lean)考虑版本、补丁、可执行链接与完整性。无摘要时比较来源，双方有摘要时按共同的最强算法判断。[遍历](Vnpm/Install/Diff.lean)合并实际与目标的子位置，穿过工作区物理目录，省略非活动节点，保留未变捆绑包下的内容。变更项记录最近的变更祖先，分开保存树顺序与[输出](Vnpm/Install/Output.lean)的栈访问顺序。过滤跨两棵树的依赖闭包，包含额外安装项。
- [差异定理](Vnpm/Proofs/InstallDiff.lean)覆盖未变判定、版本差异、摘要比较、移除条件、排除及候选位置覆盖。[输出定理](Vnpm/Proofs/InstallOutput.lean)覆盖移除计数、未安装项和 JSON 与时间无关。尚未证明编辑序列执行后的整体文件树等价。
- [551 组计划与 554 组输出对照](scripts/check_install_diff.py)使用真实 Arborist Diff 和 reify-output，比较变更类型、父项、叶子、移除及不变项的原序列表，输出保留原始 JSON 和人类可读格式，对齐可控时钟。复杂交叉链接、部分捆绑和不同操作系统使用的路径仍待补全。

### P7 七个安装命令的预演

- [命令入口](Vnpm/Commands/Install.lean)接入 `install`、`ci`、`update`、`uninstall`、`prune`、`dedupe` 的 `--dry-run` 与默认预演的 `find-dupes`。在[运行时](Vnpm/Runtime/Reify.lean)组合 P6 解析、虚拟锁验证、实际树、缺失 bin、工作区过滤和摘要。处理引擎、平台及命令特有诊断。构造工作区添加时保留上游共享请求列表的覆盖顺序，多目录指向同名本地包时会影响相对路径。
- [定理](Vnpm/Proofs/InstallCommand.lean)覆盖强制预演、全局 ci 和无安装父节点的包。脚本、linked 布局、完整捆绑与 peer 冲突说明、任意并发顺序仍待补齐。项目无变更的断言局限于测试输入，预演仍可能访问元数据并写入缓存。
- [253 组进程对照](scripts/check_install_cli.py)在禁用外连的临时项目中使用默认离线配置，覆盖七个命令、全局与工作区、失配锁、引擎、平台、清单、链接、排除、权限及错误。比较退出码、原始输出和完整快照，另行断言项目未变。人类可读的成功输出只替换经实际进程时长校验的耗时字段，保留原文于 `.lake/build/install-raw`。真实包下载和落盘另验。

### P7 目标图写锁

- [重建](Vnpm/Lockfile/Rebuild.lean)从同一棵树生成 packages 和旧式嵌套 dependencies。保留别名、相对路径、开发与可选标记、补丁及扩展摘要，跟踪访问路径截断链接环。[Yarn v1](Vnpm/Lockfile/YarnTree.lean)按广度和名称合并相容条目，冲突时保持浅层记录。
- [定理](Vnpm/Proofs/LockTree.lean)说明链接只记录目标和链接标志，失效的顶层条目及无版本的失败节点被过滤，旧式 requires 的输入排除 peer，缺少根会报错，Yarn 同有摘要时由摘要决定是否合并。
- [1110 组对照](scripts/check_lock_tree.py)覆盖 v1 至 v4、隐藏锁、是否省略注册表来源、捆绑、工作区、环和冲突，逐字比较普通或隐藏锁及 Yarn 输出。这里验证从图到文本，写盘、真实安装下的来源补全、多个文件同时失败时的恢复另验。

### P7 安装事务

- [操作模型](Vnpm/Install/Transaction.lean)记录目录创建、删除和不覆盖目标的移动。[定理](Vnpm/Proofs/Transaction.lean)说明任意成功前缀按日志逆序执行逆操作后恢复起始映射。一个位置可携带整个子树，证明以不重叠的位置为单位。[运行时](Vnpm/Runtime/Transaction.lean)在实际移动前对两端运行同一转换。项目内临时目录权限为 0700，发布前重新比较文件，替换保留原来的普通权限位，拒绝父路径链接和清单文件链接。发生恢复冲突时保留剩余备份并报错。
- [故障注入](Tests/Transaction.lean)在 7 步写盘的 8 个切分点均验证恢复。另测成功后的文件、模式、目录、符号链接、路径越界、过时快照和回滚冲突。依赖 POSIX 同文件系统的移动、稳定路径和单写入者。跨调用崩溃、并发路径替换、断电、权限继承、硬链接关系和跨文件系统迁移未保证。实际命令接入后单独检查。

### P7 实际保存清单和锁

- 六个可写安装命令支持 `--package-lock-only`。[保存](Vnpm/Install/Save.lean)处理依赖类型、保存范围、别名、工作区路径、可选项去重和原有字段位置。[运行时](Vnpm/Runtime/SaveInstall.lean)在解析前拍下可写文件快照，提交前重新比较，清理和写入共享日志。普通安装只在已有 node_modules 时写隐藏锁，有效的 ci 即使只写锁也会先清空模块目录。空本地归档不写入内容缓存，缺包名的添加在保存阶段报错。
- [定理](Vnpm/Proofs/InstallSave.lean)覆盖预演和全局开关、更新时独立保存锁、隐藏锁版本及 ci 允许的写入目标。**ci 保持 npm 的 package.json 和根 package-lock.json 不变**。原版在隐藏锁的 save 流程里还会更新已加载的非空 yarn.lock，即使没有 node_modules、使用 ci 或 --no-save 也可能发生。保留该兼容行为，未对 Yarn 作无写入承诺。清理路径、并发稳定性和外部脚本副作用不属于该定理。
- [286 组可写进程对照](scripts/check_reify.py)覆盖 6 命令、工作区、缺失与损坏的锁、权限、换行、目录、归档、补丁、扩展和 Yarn。比较退出码、输出和完整快照，另断言 ci 不写 npm 清单及根锁、用法校验失败不清理。缓存索引先验校验行摘要及时间窗口，只替换时间与相应摘要，保留原件及计时输出于 `.lake/build/reify-raw`。测试使用隔离的 POSIX 环境、忽略脚本且关闭审计。实际安装树及其失败恢复另验。

### P7 安装目录链接和清理

- [落盘计划](Vnpm/Install/Materialize.lean)检查操作目的地，[执行](Vnpm/Runtime/InstallTree.lean)在同一日志里处理依赖链接、旧包和过期 .store、清理与清单写回。ci 先按清空后的目录计算差异，再实际清理。工作区筛选保留范围外的已安装节点。预演与锁文件模式仍有各自的写入限制。
- [定理](Vnpm/Proofs/Materialize.lean)说明执行任务关联安装父包、各路径段非空且不含点段、顶层物理目录不可替换、显式工作区选择不清除整个 .store。写入依赖 Linux/POSIX 路径、ln 与单写入者假设。遇到链接形式的父目录或清单时拒绝继续，删除包链接时只移动链接本身。
- [218 个单次进程和 9 组共 42 个连续步骤](scripts/check_install_links.py)在相同路径依次比较输出、文件、权限和相对链接，另测 5 个 vnpm 路径保护场景，拒绝后全树不变。单步对照将 libuv 并发设为 1，扫描顺序模拟普通节点、作用域和链接所需的读取步骤，未保证全部异步顺序。当前仅能真正安装无钩子或忽略脚本的本地链接，缺归档、bin 和全局写入，未实现的操作在换入前拒绝。

### P7 本地归档与目录解包

- [取包](Vnpm/Runtime/Unpack.lean)按锁和取包记录检查摘要，尝试内容缓存，支持本地文件以及 --install-links 的目录打包。[写盘](Vnpm/Runtime/Extract.lean)仅在事务私有目录展开，拒绝文件和目录冲突，忽略链接和特殊类型，按位置处理 .npmignore 和 .gitignore，处理进程和配置权限掩码。在所有归档准备好后才开始替换或清理。
- [定理](Vnpm/Proofs/Extract.lean)约束携带摘要的源只能使用与声明匹配的已验证数据、路径分段、权限上界与忽略规则。文件稳定性、Linux /proc、摘要和压缩外部工具属于信任边界。尚未覆盖全部缩写路径、捆绑依赖、变更父包中未变的子包、可选依赖的解包失败及脚本。
- [181 个进程对照](scripts/check_extract.py)覆盖 tar 与 gzip、本地目录、作用域包、权限、锁、摘要、缓存、换入旧包和错误，比较原始输出、状态和全文件树。另有 8 个 ci 报错差异用例。原版通过锁校验后即清除旧模块，随后可能因文件缺失、摘要错误或空归档失败。vnpm 在这类失败时保留旧模块。分别断言原版清理、vnpm 保留、无内容缓存且其余文件与诊断一致。

### P7 可执行链接和 rebuild

- [计划](Vnpm/Install/BinLinks.lean)先处理普通包，再处理链接，按安装深度与包路径排序。每个目的地由第一个候选占用，缺少文件也不让位。[写盘](Vnpm/Runtime/BinLinks.lean)保留包链接路径，修正实际文件的权限和首行 CRLF。用普通文件替换以便回滚，不保留原硬链接关系。拒绝项目外的脚本写入、脚本链接、路径中间的链接、将目录作为 bin 清理或替换。使用 POSIX 工具，没有 Windows shim。
- [rebuild](Vnpm/Commands/Rebuild.lean)从实际库存按名称、SemVer 和目录选择。直接筛选排除捆绑子包，选中父包时默认包含捆绑项。和固定版本一致，rebuild --dry-run 仍会创建可执行链接，install 的预演限制只适用于安装计划。暂未支持全局 bin 和生命周期构建。
- [链接证明](Vnpm/Proofs/BinLinks.lean)覆盖目的地唯一、已占用目的地、路径、权限和非 DOS 原文不变，[筛选证明](Vnpm/Proofs/Rebuild.lean)覆盖名称、目录、匹配见证和捆绑排除。[136 次安装和 27 个连续步骤](scripts/check_bin_links.py)以及 [150 次重建](scripts/check_rebuild.py)比较输出流、退出状态、文件、权限和链接。另有 6 例 vnpm 路径保护和 Lean 故障注入，验证拒绝或失败后原文件内容和权限。

### P7 嵌套替换和可选分支

- [保留计划](Vnpm/Install/Retention.lean)只搬移变更包下未变化的直接子包。先从深处搬出，再按父包安装顺序放回，保留原文件、模式和 bin 链接。已被捆绑的子包由外层包处理。对可处理的取包错误，使用 P6 的依赖闭包，逐项检查可选标记及目录资格，保留警告。必需包、未实现的操作和路径检查失败仍终止安装。普通锁保留可选声明，隐藏锁和安装报告按实际保留的库存生成。
- [证明](Vnpm/Proofs/Retention.lean)约束保留项的父子关系、未变标记和未失败条件，必需项不能走可选失败分支，停用集合只含可选项且包含失败项，顶层目录不能作为清理目标。依赖标记的正确性仍依赖 P4 和 P6，尚未证明全部文件树变换。
- [156 次进程对照](scripts/check_retention.py)含 76 个嵌套场景、60 个可选场景和 20 个多层可选分支故障。覆盖父子同时升级、保留孙包、缺失 bin、旧文件、缓存和隐藏锁。[中断测试](Tests/Retention.lean)逐一在八步操作的九个边界触发异常，检查父包、子包、链接、权限所依赖的移动以及暂存目录清理。未覆盖跨文件系统和并发变更。

### P7 注册表和远程安装

- [来源判定](Vnpm/Install/RegistrySource.lean)从有效入边推导注册表身份，考虑别名、根与工作区、普通 peer 和捆绑项。先按主机及可选路径前缀改写，再检查所有选中的注册表是否一致、目标是否位于其范围。没有证据时保留普通 allow-remote 检查，读取内容缓存也经过策略。缺少 resolved 的锁按确切版本[取回清单](Vnpm/Runtime/InstallDownload.lean)。以深度及差异访问顺序安排下载，校验摘要后再写缓存或换入目录。
- [来源证明](Vnpm/Proofs/RegistrySource.lean)覆盖协议、主机、路径、混合注册表、缺失证据、地址与豁免一致性和队列重排。未证明 URL 解析与 WHATWG 全面等价、并发 HTTP 完成顺序或全部覆盖声明组合。审计和生命周期仍单独跟进。
- [576 个地址与 295 个进程对照](scripts/check_install_registry.py)覆盖别名、作用域、镜像、多个包、缓存、可选依赖、HTTP 错误、弃用警告和不同布局。在独立的本机端口逐项核对有序请求、头、正文、输出和全文件树，校验并保存原始缓存行。多包对照设置单个连接与 libuv 文件线程以控制顺序。
- 另有 **5 个完整性差异**。两例省略 resolved 的锁提供错误 SHA-1，清单返回正确 SHA-512，原版只校验合并后的最强算法，vnpm 额外检查原锁的独立约束。三例 no-store 远程地址在清单读取和解包间改变内容，原版安装变化后的包，vnpm 保留先前测量值，重试后仍不匹配就拒绝。分别断言原版成功、vnpm 失败且无内容缓存、无项目变更，未计作一致。

### P7 安装时应用补丁

- 在[私有暂存目录](Vnpm/Runtime/PatchApply.lean)内按顺序[解析](Vnpm/Patch/Parse.lean)并[应用](Vnpm/Patch/Apply.lean) unified diff。解析依赖时保存字节与摘要，解包后再读一次，二者都一致才继续。匹配允许行号偏移，要求上下文与待删行吻合。修改普通文件保留权限，新增文件要求不存在，删除前也检查内容。拒绝路径穿越、点目录、.git、符号链接、特殊文件和超过 64 MiB 的目标。未证明与 jsdiff 所有畸形输入、混合换行和异常编码完全等价。
- 失败时不发布暂存内容。只有显式 CLI --ignore-patch-failures 能忽略应用失败，不能忽略读取或摘要错误，不能用于 ci 或跳过侧存储中的失败。与原版一样，显式忽略多文件补丁的失败会保留同一补丁中此前成功的文件修改，输出警告且不记录该补丁。普通项目应修复补丁后再安装。
- [证明](Vnpm/Proofs/PatchApply.lean)覆盖匹配位置的内容和边界、游标单调、未变片段、目标分段、新增排他、删除校验和写锁前按位置移除被忽略的记录。[2,604 组 jsdiff 对照](scripts/check_patch_apply.py)含偏移、重复行、空行、无末尾换行与 CRLF。[164 个本机注册表命令对照](scripts/check_install_patch.py)检查真实安装结果、普通和隐藏锁、v4 升级、ci 校验、可选依赖、权限与错误输出。另以 Lean 测试复现补丁被替换、消失及目标为外部链接。

### P7 查看与移除补丁

- [patch ls 与 rm](Vnpm/Commands/PatchCatalog.lean)复用选择器胜出顺序，统计实际节点并只向冲突的范围报告歧义。按名称或显式版本移除登记，先检查孤立文件的路径，再用事务写清单和移除文件，随后调用安装流程同步依赖和锁。[定理](Vnpm/Proofs/PatchCatalog.lean)刻画删除及保留条件、版本、共享文件和允许的相对路径。普通 rm 的登记变更和后续安装是两次操作，如原版一样，即使后者因未使用的补丁失败，已移除的登记也不会自动恢复。原版 patch rm --dry-run 也会修改登记及删除文件。严格脚本审核的失败恢复待 P8 接入。
- [177 个离线与 48 个本机注册表用例](scripts/check_patch_catalog.py)对照输出、文件、模式、链接、锁和 HTTP 请求。另有 4 个差异单列。原版在临时 fixture 中经目录链接删除外部补丁，或移除 .npmrc、重写当作补丁的根锁，vnpm 报 EPATCHUNSAFE 并保留文件。另有两个选择器以不同相对写法引用同一路径，原版删除文件，vnpm 保留，双方均报告剩余选择器未使用。

### P7 提取编辑目录与提交补丁

- [patch add](Vnpm/Commands/PatchAdd.lean)按安装版本和来源筛选，显式范围无匹配时查询注册表。对确切版本下载，检查摘要并修正 bin 权限。支持简写、作用域包、--edit-dir 和随机临时目录。[编辑目录](Vnpm/Runtime/PatchEdit.lean)拒绝路径中的链接、项目和当前目录的祖先、Git 仓库根。原版可清空已有非空目录，vnpm 要求命令行同时明确给出 --edit-dir 和 --ignore-existing，避免配置文件触发清除。两例差异单独验证。在稳定 POSIX 目录、可信临时目录和 /usr/bin/mktemp 下工作。
- [patch commit](Vnpm/Commands/PatchCommit.lean)与清洁归档比较，按 UTF-16 顺序[生成补丁](Vnpm/Patch/Create.lean)。排除根 package.json、更新标记、.git 和 node_modules 目录，保留行尾制表符，以 /dev/null 标记增删。写入前必须重新解析完整补丁，检查文件顺序、路径及逐一重放的结果。比较对象是 UTF-8 解码后的普通文件文本，不保证还原二进制、链接和权限。拒绝不可表示的路径与无法重放的差异。默认仅在成功后移除编辑目录，--keep-edit-dir 保留。冲突标记仅能处理同包的登记。
- [选版](Vnpm/Proofs/PatchSelection.lean)、[重放](Vnpm/Proofs/PatchCreate.lean)与[登记证明](Vnpm/Proofs/PatchRegistration.lean)覆盖来源检查、候选约束、标记权限、重放和元数据排除。[add](scripts/check_patch_add.py)对照 66 个离线、88 个注册表用例与 2 个随机目录，检查六位后缀和对应文件，只归一化目录名并留下原始输出。[commit](scripts/check_patch_commit.py)对照 24 个离线与 105 个本机注册表用例。[373 组补丁](scripts/check_patch_create.py)核对原版 diffDirs 的字节以及 Arborist 重放的文件。[16 步连续执行](scripts/check_patch_cycle.py)复用同一项目与缓存，检查重新安装、ci 及 rm 后的三个文件和清单。所有网络仅使用隔离本机端口。严格脚本模式失败后的登记恢复仍交 P8。

### P7 更新与合并补丁

- [patch update](Vnpm/Commands/PatchUpdate.lean)从补丁文件名恢复基线，在虚拟库存选择目标或接受 --to。拒绝无效版本、重复目标和覆盖已有登记。用两份独立校验的包和旧补丁在[临时 Git 仓库](Vnpm/Runtime/PatchRebase.lean)三方合并。只使用 /usr/bin/git，关闭外部配置、模板、钩子、传输和自动维护。归档和补丁都不得写入 Git 管理目录。外部 Git 的合并语义、POSIX 元数据、目录稳定性和清理是信任边界。
- 无冲突时生成并重放补丁，更新登记和锁，保留仍适用的范围。冲突时只交付编辑目录和标记，后续 commit 按确切登记改名或保留范围，不自动换入模块。沿用编辑目录保护。未覆盖工作目录清理失败、外部 Git 故障的全部诊断及脚本审核失败的恢复。
- [证明](Vnpm/Proofs/PatchRebase.lean)检查目标不同、不会覆盖现有登记和两份归档的路径约束。[65 个离线、129 个注册表进程与 12 步连续对照](scripts/check_patch_update.py)含失效、删除冲突、清洁合并、空补丁、标记、同名和范围、清单更新、缺失与越界路径、更新后真实安装，比较完整请求、输出和文件。[单测](Tests/PatchRebase.lean)另查两种 Git 元数据位置均在导入前被拒绝。

### P7 全局安装及命令所有权

- [全局布局](Vnpm/Runtime/GlobalLayout.lean)在独立 prefix/lib 中进行浅层安装、更新与卸载。全局不保存清单和锁。命令放入 prefix/bin，重建和安装都检查已有目标。卸载也处理旧版 share/man 的归属链接，不新建手册链接。显式全局安装 npm 会先单独读取清单，用目标 npm 自身的版本及当前 Node 做引擎检查，对应 test/lib/commands/install.js 的 npm i -g npm engines check 三例。
- 包、全局链接、显式目录的脚本各在自己的文件系统上暂存。只接受真实目录，拒绝祖先链接、未知的外部脚本根和强制覆盖目录。沿用事务的单写者假设，未覆盖进程崩溃、并发替换或多个暂存目录清理途中失败的原子性。[证明](Vnpm/Proofs/GlobalLayout.lean)涉及引擎约束、已有文件所有权、路径组成、旧版手册节号及外部来源授权。[故障测试](Tests/GlobalLayout.lean)在修改包、链接、脚本字节和权限后抛出异常，确认三个目录均恢复。
- [全局对照](scripts/check_install_global.py)仅使用临时 prefix，329 个离线进程、72 个本机注册表进程与 24 步连续操作逐项比较，另查 7 个 vnpm 路径拒绝。12 个差异单列。原版在 8 例中会把其他命令或普通文件随旧包一起移除，vnpm 保留它们。4 例中归档和链接争用同一命令，原版在 EEXIST 后留下 bin 目录或悬空链接，vnpm 在写入前失败。区分大小写的 POSIX 文件系统按精确路径检查归属。空名称目录的全局安装按物理目录名放置，本地安装的空名称边保存规则仍待补齐。

### P7 双向 link

- [link](Vnpm/Commands/Link.lean)先排除指向本项目的参数。无参数把项目或指定工作区注册到全局，有参数先按名称复用全局顶层包，安装缺少的包，再将物理目标链入本地。固定基线的 npa 结果没有 version 属性，因此已安装的 p@1 也会满足 link p@2 的名称查询。两次安装独立提交，全局安装成功后本地操作仍可能失败，例如无名归档参数和拒绝目录依赖。默认关闭 install-links、主动裁剪和清单保存，允许显式保存类型。遇到符号链接项目时锁文件相对配置的项目路径记录位置，实际文件操作以真实根目录为准。
- [证明](Vnpm/Proofs/Link.lean)覆盖缺失判定、目标路径、保存默认值、目录授权和关闭 install-links。[锁记录证明](Vnpm/Proofs/LockTree.lean)保留普通项目的原有记录以及根键。只读全局目录查找可经过符号链接。写入仍受全局目录检查约束，非显式指定的外部链接目标只能使用无需修复的脚本。空名称不会授权用整个全局 node_modules 作为包。
- [差分](scripts/check_link.py)对应 test/lib/commands/link.js 的无参、工作区与 --save、保留已有包、符号链接前缀和井号路径，另测缺少全局目录、损坏清单、版本约束、归档、重复参数、权限和错误恢复。465 个离线与 40 个本机注册表用例、28 步连续执行。另有 3 例中原版从既有全局链接改写外部脚本，vnpm 拒绝并恢复本地现场。未覆盖脚本策略与全部符号链接锁文件的反向加载。

### P7 linked 物理布局

- [图转换](Vnpm/Install/Isolated/Graph.lean)区分逻辑依赖、工作区和本地链接，处理省略范围、可选依赖、legacy-peer-deps 与 peerDependenciesMeta。按 upstream isolated-reifier.js 的顺序遍历有环图，[存储键](Vnpm/Install/Isolated/Key.lean)取各节点的首条路径、版本、来源和补丁摘要，按 UTF-16 排序。信任[固定的 OpenSSL 后端](Vnpm/Runtime/IsolatedKey.lean)实现 SHAKE256，检查 16 字节长度。性能上目前每个包一次进程调用。
- [布局](Vnpm/Install/Isolated/Layout.lean)分别记录逻辑来源、物理目录、链接目标以及筛选时用的工作区记录。[证明](Vnpm/Proofs/Isolated.lean)检查存储位置和组成、根与工作区省略规则、重复访问、补丁后缀和同键更新顺序。[293 张图](scripts/check_isolated.py)逐个比较 Arborist.createIsolatedTree 的有序子节点类型、路径、名称、目标、来源和可选标记，含 96 组固定种子的图。真实安装见下一节。

### P7 linked 安装与清理

- [差异计划](Vnpm/Install/Isolated/Plan.lean)依据物理位置、已有链接的真实目标和缺失的 bin 计算工作区内的动作。实际[取包和写入](Vnpm/Runtime/Linked.lean)保留原始逻辑节点的来源约束。根锁保留逻辑图，[隐藏锁](Vnpm/Install/Isolated/Hidden.lean)按隔离树写入链接、存储容器和工作区。代理没有独立的 integrity 字段，因此旧锁重用的第二次安装可省去隐藏锁的摘要。下载前仍检查逻辑节点的摘要约束，验证后才能写缓存或解包。
- [文件操作](Vnpm/Runtime/LinkedFiles.lean)及[清理](Vnpm/Runtime/StoreCleanup.lean)共用安装事务，可恢复已移走的旧目录。只清理项目内的工作区，保留指向外部的顶层链接。按需更新未变化链接的 bin。只写锁和预演均不执行扫尾。[证明](Vnpm/Proofs/Linked.lean)覆盖可写槽位、拒绝未声明工作区的自身链接、隐藏锁链接、保留有效包、非包目录、外部链接与有效命令。未证明 POSIX 调用和模拟文件系统的等价性。
- [差分](scripts/check_install_linked.py)对应 Arborist test/isolated-mode.js 的 subsequent linked install、orphan sweep、workspace-filtered install 和 test/arborist/reify.js 的 install strategy linked。379 个离线、118 个本机注册表用例和 78 步连续操作覆盖切换策略、作用域包、错误链接、缺失 bin、可选失败、别名、补丁和提交后再安装。另测 4 个指向外部的父目录链接拒绝后原树不变。与原版分别断言 2 个过期普通文件的保留，以及 3 个原版忽略逻辑摘要装入不同内容、vnpm 拒绝的场景。尚未覆盖任意组合的跨工作区 peer 冲突、Windows shim 和脚本策略。

### P7 归档内的捆绑依赖

- [安装](Vnpm/Runtime/InstallTree.lean)先提取声明捆绑项的归档。在[私有解包目录](Vnpm/Runtime/BundleScan.lean)按 node_modules 层级和作用域扫描，按位置接入有标识的子包。[图合并](Vnpm/Install/BundlePayload.lean)移除已被捆绑副本遮住且无外部引用的分支，重算依赖标记与报告，保留 P6 证书原有的逻辑图。发现的子包不自动取得下载或脚本授权。未声明的多余包保留根锁记录，在实际目录和隐藏锁中清理。预演与只写锁在临时目录检查内容，可记录缺失包标识的目录。普通安装受 rebuild-bundle 和 bin-links 控制，linked 模式按原版的代理清单处理。
- [证明](Vnpm/Proofs/BundlePayload.lean)约束接入位置与独立来源字段，确保捆绑内容的位置不参与单独取包、替换或从旧目录恢复。[Lean 测试](Tests/BundlePayload.lean)验证重复路径、外部引用与转移依赖。未覆盖的输入包括损坏锁中缺失的深层捆绑、目录元数据不完整、边界嵌套顺序和跨平台文件系统。扫描深度上限 512。新的安装库存未被声明为已通过 P6 外部依赖校验的逻辑图。
- [差分](scripts/check_install_bundles.py)对应 Arborist 的 rebuild the bundle、do not rebuild the bundle 和 multiple bundles at the same level，包含 302 个本地用例、50 个本机注册表用例和 56 个连续步骤。另有 4 个归档携带未声明的额外包，原版发出两次额外元数据查询并收到 404，vnpm 不发这两个请求，其他观察值一致。2 个本地链接的预演或只写锁出现同名相邻目录，原版将无关文件打包写入缓存，vnpm 拒绝，测试分别检查缓存内容。

### P7 替换计划的目标状态

- [任务分配](Vnpm/Install/Assign.lean)核对实际安装动作、预备包和目标路径。工作区链接和已解包的目录通过同一接口交付。[运行时](Vnpm/Runtime/Transaction.lean)观察目标后预留备份，依次执行[替换计划](Vnpm/Install/Replacement.lean)中的移动。旧目录先退到备份，再发布新内容。
- [批量证明](Vnpm/Proofs/Replacement.lean)要求所有源就绪、按目标是否存在分配空闲备份，所有参与位置两两不同。在这些前提下任意长度的替换序列都能成功，旧内容移入备份，预备位置清空，序列外位置不变，按日志撤销能恢复原状态。[任务定理](Vnpm/Proofs/Assign.lean)进一步给出删除目标为空、新包恰为暂存值、实际目标等于所求节点位置。目录视为单个不透明值，要求位置代表互不覆盖的子树。父子嵌套替换需分批使用结论。证明范围不含父目录创建、保留子树的拆分和合并、临时包的内容正确性、并发操作或 POSIX 实现。
- [临时目录测试](Tests/Replacement.lean)比较混合添加、替换、删除及删除缺失项所产生的 4 次实际移动与计划，逐位置对照文件内容，在 5 个前缀处注入故障并验证恢复。另检查缺少预备包、删除误传预备包和变更目标不一致均会拒绝。

### P3/P7 工作区更新

- [version](Vnpm/Commands/Version.lean)按选择顺序逐包修改，全部成功后才触发更新。[init](Vnpm/Commands/Init.lean)按模板路径注册，随后从规范化清单读取有名称的成员。两者在写入前检查严格模式下的脚本策略冲突。[更新计划](Vnpm/Install/WorkspaceUpdate.lean)只将名称传入 update，后续[安装](Vnpm/Runtime/WorkspaceUpdate.lean)仍会补齐其他成员链接。默认不改依赖范围，显式 save 生效，可写根锁与隐藏锁。--dry-run 仅预演后续安装，前面的版本或模板写入仍发生。与原版一致，安装失败不会撤销已经完成的逐包写入。
- [定理](Vnpm/Proofs/WorkspaceUpdate.lean)给出严格策略拒绝、禁用同步和空成员跳过的充要条件，并验证更新名单、无额外增删、全树比较和显式保存来源。[模板证明](Vnpm/Proofs/InitWorkspace.lean)约束待同步目录、根标志和授权前提。[差分](scripts/check_workspace_update.py)对照 246 个临时项目、36 个回环注册表用例与 24 个连续操作步骤。覆盖隐式选择、作用域、预发布、已有锁、依赖交叉、版本钩子、错误、linked 与重复 ci。项目内安装脚本及策略内容的处理接入 P8，外部初始化器还需 exec。

### P8 显式脚本与生命周期命令

- [脚本命令](Vnpm/Commands/Run.lean)支持 run、run-script、test、start、stop、restart，脚本列表的分组、JSON 缓冲、parseable 和工作区分隔。缺少 start 时即便存在 server.js 仍报告缺失。默认 restart 先尝试 stop 再运行 start，用 POSIX 函数将内建脚本中的 npm 指向当前可执行文件。普通脚本内容交给所选 shell。显式请求可以执行包中指定的任意命令，调用者须信任该项目。
- [事件计划](Vnpm/Lifecycle/Run.lean)与[定理](Vnpm/Proofs/Run.lean)覆盖主事件及其参数、忽略自动钩子时仅保留主事件、请求缺失与 if-present、附加钩子的来源和空参数。[执行器](Vnpm/Runtime/Script.lean)为每个子进程设置包变量、当前事件、命令名、node-gyp 和逐层 bin 搜索路径。在工作区内先输出错误再继续，最后一个失败决定退出码。证明未涵盖 shell 执行、子进程结果或脚本副作用。
- [501 个离线对照](scripts/check_run.py)覆盖原始流、退出码、文件、运行顺序、参数引用、空脚本、脚本缺失提示、预设 env 和 restart、跨工作区失败后继续。使用自建脚本和临时可执行文件，禁用外部 TCP。env 的测试替身只打印选定环境项，npm_execpath 按各自的实际入口验证。脚本列表转换稀疏数字键时最多分配 1048576 项。信号、项目引擎检查和非 POSIX shell 单独跟踪。

### P2/P8 项目环境检查

- [约束](Vnpm/Package/DevEngines.lean)按清单顺序检查 runtime、packageManager、cpu、os 与 libc。支持单项或多个候选、版本范围与字面版本。候选中的格式错误会直接中止，全部不匹配时用最后一项的 onFail，download 按错误处理。[证明](Vnpm/Proofs/DevEngines.lean)给出全部候选失败才报告、最后策略生效、阻止执行的充要条件和警告集合。
- [分发](Vnpm/CLI/Dispatch.lean)在工作区支持检查后、未知配置报错前调用[运行时](Vnpm/Runtime/DevEngines.lean)，从项目根清单取约束。全局模式与用法输出跳过。test 等嵌套进入 run 的命令会再次检查，按原版保留两次警告。当前系统信息取自 Node、libuv、系统 ldd 文件与 getconf。未覆盖 Linux 以外平台及某些缺少这些工具的发行版。
- [263 个命令对照](scripts/check_dev_engines.py)检查缺少字段、错误优先级、候选、警告顺序、强制模式、空列表、颜色、全局模式和工作区。使用临时安装项目和写标记的受控脚本，检查拒绝后的清单、标记与安装目录。

### P8 前台子进程

- [Lean 接口](Vnpm/Runtime/Posix.lean)检查 NUL、环境键并将子进程自己的 PATH 候选交给 [Linux 进程接口](native/process.c)。使用 fork、execve、错误管道和 waitid / waitpid，转发 SIGINT、SIGTERM 到单个前台子进程，收割之前等候并发处理器退出。只在子进程修改 cwd 和环境。对自行收到致命信号的脚本，CLI 将信号重新发送给自己，SIGPIPE 按 Node 的忽略行为报告命令失败。
- [证明](Vnpm/Proofs/Process.lean)检查状态编码的退出、信号和启动失败区间，区分信号和 128 加信号的主动退出，验证带路径的可执行名绕过 PATH。C、libc、内核与实际信号投递属于可信 I/O，未作为 Lean 证明依据。当前只支持一个前台子进程，依赖 Linux、glibc 开发头文件、Lean 自带 Clang。Windows、Node 特有的 SIGUSR1 调试行为、无解释器标记的自定义 shell 和部分启动失败诊断尚未对齐。
- [本地测试](Tests/Process.lean)验证参数截断拒绝、目录、环境、权限与查找。[差分](scripts/check_signals.py)比较 70 个主动退出与信号结果和 12 个就绪后直接发给 CLI 的信号，包含脚本捕获、返回值、标记文件及后置事件。

### P8 安装脚本审核与授权维护

- [来源识别](Vnpm/Lifecycle/ScriptIdentity.lean)只使用已解析地址、入边和链接确定授权身份。注册表地址缺少版本时只从入边取名，精确版本批准不生效，拒绝继续生效。存储区链接须一致，普通链接可按本地来源匹配。[解析](Vnpm/Lifecycle/AllowScripts.lean)分别验证配置与清单，按优先级选择一份策略，保留三态判定和拒绝优先。参考基线只用布尔值授权，不接受 dist-tag 和普通范围。项目安装禁止从 CLI 和环境临时加白。
- [审核](Vnpm/Lifecycle/Review.lean)和[磁盘读取](Vnpm/Runtime/Review.lean)区别锁文件标记、清单脚本与 binding.gyp，待审核列表不包含工作区、链接条目和捆绑包。单工作线程时按同层优先读取磁盘，隐藏锁直接保留清单次序。读取顺序仍受文件系统并发影响。合成提示只作报告。
- [命令](Vnpm/Commands/InstallScripts.lean)处理 ls、approve、deny、prune 和两个独立别名，支持按名称和范围选择、全部待审核项、JSON、固定版本和拒绝已有冲突。[写入](Vnpm/Lifecycle/Approval.lean)清理过期的单版本批准。**缺少可固定版本时按原版退回全版本批准并警告。只有 prune 支持 dry-run 预览，approve 与 deny 传入该标志仍写入清单。** 依赖脚本执行接入下方 P7/P8 阶段。
- [身份与授权定理](Vnpm/Proofs/AllowScripts.lean)覆盖版本未知、别名、来源建议条件、拒绝优先、项目策略隔离。[审核证明](Vnpm/Proofs/Review.lean)约束待审项、保留与移除的充要条件，证明仍匹配活跃脚本的条目不被移除。[修改证明](Vnpm/Proofs/Approval.lean)验证写入拒绝、保留冲突和按名授权条件。证明不涵盖磁盘竞态和外部输入真实性。
- [数据差分](scripts/check_allow_scripts.py)包含 354 组身份与策略、480 组来源优先级、1,440 组脚本枚举。[487 个 CLI 对照](scripts/check_script_commands.py)比较输出、退出码、清单字节和所有安装文件，含隐藏锁、嵌套版本、别名、Git、路径、捆绑、全局模式拒绝和错误。测试脚本带标记，审核命令不会执行它们。

### P7/P8 rebuild 的脚本执行

- [命令入口](Vnpm/Commands/Rebuild.lean)在选择目标后按实际树检查严格策略，加载隐藏锁标记与本地 binding.gyp，再做构建前检查。[队列](Vnpm/Lifecycle/Build.lean)按深度和路径排序，普通依赖先于链接，依次运行 preinstall、仅链接的 prepare、bin 链接、install、postinstall。工作区受信，普通依赖要求明确允许，显式绕过策略的选项会放行所有脚本。ignore-scripts 优先级更高。只有显式通过危险开关时，rebuild 才会执行项目根的安装脚本。
- [授权证明](Vnpm/Proofs/Build.lean)追溯每个已安排的事件及其清单来源，证明在未绕过策略的情况下，未获明确授权的非工作区脚本不会进入执行计划。验证忽略脚本产生空队列，以及 bin 不受脚本授权影响。未证明脚本内容本身、终端行为、并发顺序或任意外部副作用。
- [运行时](Vnpm/Runtime/BuildScripts.lean)按阶段等待所有已启动的进程。前台串行运行。后台按 Node 可用并行度减一且至少一个的规则调度，失败后停止分配并等待已启动的任务。多个并发失败时诊断及完成顺序可能随调度变化。[Linux 接口](native/process.c)使用独立管道与 poll 排空输出，区分信号、主动退出和 exec 失败。输出在内存缓冲，受可用内存限制。node-gyp 仍依赖本机或包提供的可执行文件。
- [408 个新增 CLI 对照](scripts/check_rebuild_scripts.py)覆盖无授权、明确拒绝、工作区、版本未知、根包、全量绕过、过滤、隐藏锁、前后台错误、信号、环境、模拟 node-gyp、并发同步和 bin 时间点。另保留原有 rebuild 对照。[本地测试](Tests/Process.lean)检查双管道共 327674 字节输出及状态标签。

### P8 项目根脚本与组合测试命令

- [事件选择](Vnpm/Lifecycle/Install.lean)对本地、无新增参数的 install 在解析前运行 preinstall。ci 先验证锁，非预览时清理根和各工作区的 node_modules，再运行 preinstall。有实际前置脚本时，清理先单独提交，脚本失败不会恢复旧目录。没有前置脚本时，vnpm 保留 P7 的暂存校验。清理后仍检查此前记录的清单和项目锁，外部改动可能触发拒绝写入。
- [运行时](Vnpm/Runtime/RootScripts.lean)在安装成功后按 install、postinstall、prepublish、preprepare、prepare、postprepare 顺序重新读取当前清单。脚本产生的外部副作用无法回滚。**即便传入 --dry-run 或 --package-lock-only，原版和 vnpm 仍会执行项目根自动脚本。需要禁用时使用 --ignore-scripts。**
- [install-test 与 install-ci-test](Vnpm/Commands/InstallTest.lean)仅将参数传给安装步骤。成功后显式调用 test，沿用外层命令名和已输出的通知。--ignore-scripts 跳过自动钩子，仍运行显式 test。缺少 test 时将 JSON 错误并入安装摘要，实际执行时在首个测试脚本结束后刷新摘要。
- [7 条定理](Vnpm/Proofs/RootLifecycle.lean)约束禁用脚本、指定依赖、前后置条件、显式命令、默认 node-gyp 和非零状态中止测试。[319 个对照](scripts/check_root_lifecycle.py)检查命令行输出、退出与信号、清单、锁、模块目录和事件记录，含工作区、动态生成依赖和模拟 node-gyp。使用本机受控脚本，不涵盖任意脚本、并发修改或系统工具链。

### P7/P8 安装过程中的脚本与审核

- [安装入口](Vnpm/Runtime/ExecuteInstall.lean)先固定项目授权，再运行根前置脚本。install、ci、update 对理想树做严格预检，ci 在清理之前拒绝。实际安装接入 [Build 队列](Vnpm/Runtime/BuildScripts.lean)，分普通包与链接两轮，启动前对两轮重新检查磁盘脚本和 binding.gyp。工作区及允许的依赖可执行脚本。未审核、显式拒绝及捆绑子包默认不能执行。显式危险绕过不覆盖 ignore-scripts。
- [事务](Vnpm/Runtime/InstallTree.lean)在必需脚本失败后回滚已记录的安装操作。可选失败按闭包清除，项目锁仍保留完整图，隐藏锁和输出反映实际状态。前台脚本信号区分安装文件阶段的捕获、普通退出和清理后转发。只保护 vnpm 管理的变更，无法回滚任意脚本的外部操作。脚本自行修改事务路径可能使恢复失败，此时保留备份并报错。
- 树变化并成功写入后，本地非预览安装按顺序处理 predependencies、dependencies、postdependencies，再处理项目根的安装后事件，随后[报告](Vnpm/CLI/InstallScriptsLog.lean)工作区误放的授权和待审核脚本。已提交后的脚本失败保留安装结果。独立的审核策略只影响严格拒绝，不授予执行权限。
- [7 条定理](Vnpm/Proofs/ScriptReify.lean)验证树变化事件准入、未授权与捆绑包禁入、单独审核对执行队列无影响、停用节点排除及更新脚本时其他字段保持。[差分](scripts/check_dependency_scripts.py)含 1,008 个离线和 180 个本机注册表对照，覆盖批准与拒绝、别名、来源、前后台、信号、全局、可选失败、捆绑包、生成的默认钩子和锁。另单独验证 7 个拒绝后的差异，原版留下 3 个空父目录或 4 个新建链接，vnpm 回滚这些变更。外部脚本只用测试自带的程序。linked 存储、目录打包准备步骤、link 和 patch 的专门行为继续跟踪。

### P4/P7/P8 linked 存储、工作区和不变链接

- [存储构建](Vnpm/Runtime/LinkedScripts.lean)用逻辑树判断来源、授权和可选依赖失败范围，在物理位置执行。[脚本计划](Vnpm/Lifecycle/LinkedBuild.lean)区分存储包、指向存储包的链接、普通目录和工作区兼容链接。指向存储包的链接只参与 bin，显式目录依赖没有 prepare，工作区兼容链接有 prepare。两类代理都需要脚本授权。隐藏锁记录代理脚本。目录原来就有 scripts 对象时，自动补出的 node-gyp 命令也影响项目锁的脚本标记。
- [实际树](Vnpm/Graph/Actual.lean)和[隐藏锁读取](Vnpm/Graph/Cached.lean)在 linked 策略下给未声明为依赖的工作区补逻辑链接，不覆盖已存在的位置，不掩盖应当物化的缺失链接。普通安装[保留项目直接管理的链接](Vnpm/Install/Rebuild.lean)进入重建，即使差分未变。
- [8 条定理](Vnpm/Proofs/LinkedBuild.lean)约束不变链接的选择、逻辑补链的前提、物理与逻辑位置对应、脚本授权来源以及存储链接的禁入。[差分](scripts/check_linked_scripts.py)包括 645 个离线和 225 个本机注册表用例。[连续执行](scripts/script_sequence.py)对比 76 个步骤，检查重复安装、禁用脚本、ci、脚本计数、缓存、工作区磁盘位置、ls、query、explain 与 dedupe。

### P7/P8 npm link 脚本

- [link](Vnpm/Commands/Link.lean)在处理带参数的请求时先读取项目授权。缺包时先在全局前缀做严格预检和安装，再把已安装的目标链接进本地项目。两步[使用同一个授权快照](Vnpm/Lifecycle/Link.lean)，各自按对应根目录匹配来源，共享脚本会话。第二步失败不撤销已经提交的第一步。
- 无参数导出项目时，严格模式只用项目策略做审核。被链接的项目及所选工作区路径不触发严格拒绝，普通项目授权不使其安装脚本自动运行。显式绕过与禁用仍遵循通用规则。构建新链接目标时沿用安装名，供审核记录展示。
- [5 条定理](Vnpm/Proofs/LinkScripts.lean)涵盖两阶段的授权、预检与报告，导出项目时的审核路径与执行隔离。[差分](scripts/check_link_scripts.py)匹配 787 个离线、96 个本机注册表和 16 个全局脚本改写授权的用例。另验证 70 个回滚差异。原版在严格拒绝后可能保留空目录，脚本失败时还可能留下新链接。vnpm 撤销当前阶段创建的目录和链接，保留脚本在已有目录内写入的记录。

### P7/P8 隐式更新与 patch 审核

- [隐式更新策略](Vnpm/Lifecycle/Implicit.lean)将审核与执行授权分开。[工作区](Vnpm/Runtime/WorkspaceUpdate.lean)在版本脚本或模板写入前读取严格策略，后续即使脚本改写根清单也使用原始授权快照。空审批同样会固定。审核通过不自动授予依赖执行权。更新失败仍保留已经完成的版本或模板写入。
- [补丁命令](Vnpm/Commands/PatchCatalog.lean)在改动前处理严格配置冲突。遇到安装阶段的 ESTRICTALLOWSCRIPTS，按原始清单与补丁内容[恢复文件](Vnpm/Runtime/Transaction.lean)。旧文件保留模式，新文件撤销，已创建的父目录保留。严格删除延迟到安装成功。其他错误按原版保留已提交的元数据。恢复前核对每个文件的最新字节，拒绝覆盖并发改写。脚本执行期间不持有元数据事务。此处仍假定单写者与可信文件系统。
- [7 条定理](Vnpm/Proofs/Implicit.lean)涵盖审核来源、空执行授权、严格拒绝的结构化识别、延迟删除和恢复写入内容。静默日志不影响恢复。[本地测试](Tests/Implicit.lean)注入恢复中断和过期文件。[差分](scripts/check_implicit_scripts.py)含 280 个工作区、54 个脚本改写审批、262 个本机注册表补丁用例，含 32 个信号场景，比较诊断、退出、文件和模式。

### P5/P7/P8 本地目录归档的 prepare

- [准备策略](Vnpm/Lifecycle/Prepare.lean)按实际传入的目录路径匹配授权，忽略依赖自称的包名、版本与地址。自动安装必须得到目录授权，`diff` 的当前项目和直接指定的目录可按显式请求准备。两者都尊重明确拒绝和 `--ignore-scripts`。允许全部脚本的显式选项仍不能越过禁用开关。匹配使用规范化的词法路径，仍假定授权目录及其符号链接在执行期间可信且稳定。
- [运行器](Vnpm/Runtime/Prepare.lean)只调一次 prepare，找不到 shell 时按 pacote 重试。前后台分别使用终端与捕获通道。来源、完整性、脚本工作目录和父命令均传入子进程。完成后重读清单与忽略规则，再剥离补丁声明、选取文件并生成归档。普通安装不为失败的 prepare 提前创建缓存。即使预览或只写锁，读取捆绑依赖也可能触发已授权的 prepare，linked 同样检查并在项目锁保留逻辑子包。
- [diff](Vnpm/Runtime/Diff.lean)对 node_modules 直接读取，两个不同源目录的后台脚本可以并发，前台共用终端按序执行。先准备再打包，前台 SIGPIPE 时允许已准备的另一目录完成缓存。原版同时拉取两份归档，耗时不同的失败命令与并发写入顺序仍可能有差异。
- [6 条定理](Vnpm/Proofs/Prepare.lean)证明实际命令选择、禁用与拒绝、自动执行必须获批、直接目录的默认值和注册表名称隔离。[差分](scripts/check_prepare.py)匹配 409 个 CLI 场景，含 ci、脚本改写清单、信号、捆绑归档、缓存和双向等待。另有 61 个授权差异。原版在本地目录打包时即使依赖未获批或已明确拒绝，也可能运行 prepare。vnpm 阻止执行，测试限定差异为源包外的一份标记文件，仍比较完整归档、缓存、输出和退出结果。

### P8 explore 和 edit

- [路径和命令选择](Vnpm/Lifecycle/Browse.lean)按模块目录限定词法范围。explore 将多余的父路径限制在模块目录内，解析到模块目录本身则报用法错误。交互时显示路径并保留退出码，显式参数拼接成 shell 命令，空命令回退到配置的 shell。自动脚本开关不影响这个显式入口。
- [edit](Vnpm/Commands/Browse.lean)合并作用域包名并插入嵌套 node_modules。直接给编辑器传 argv 和命令环境，编辑完成后重读清单、审核策略并对目标目录执行 rebuild。非零退出与启动失败不会重建。按原版行为，编辑器因信号退出时仍会重建。目录下的符号链接可指向外部安装，运行编辑器前须信任项目和配置。
- [命令补全](Vnpm/Runtime/Completion.lean)对 explore、edit 和 uninstall 逐级读取作用域包名，区分全局与本地候选。目录不可读时与原版一样不返回这组候选。[路径与执行证明](Vnpm/Proofs/Browse.lean)和[候选来源证明](Vnpm/Proofs/Completion.lean)新增 9 条定理。
- [差分](scripts/check_browse.py)对照 647 个离线 CLI 用例，其中 120 个覆盖补全。另验证 6 个安全差异。原版允许给编辑器传空名称、模块根或含父目录的路径，vnpm 拒绝这些输入，也拒绝绝对路径。脚本测试只使用自编写的临时编辑器、命令和包。

### P8 npx 参数和 exec 命令

- [入口参数转换](Vnpm/CLI/Npx.lean)跟踪选项值、废弃参数、可选值和首次命令位置，独立处理 `-p`、`--shell`、`--no-install` 与组合简写。[6 条定理](Vnpm/Proofs/Npx.lean)覆盖位置参数、分隔符和选项值的边界。[差分](scripts/check_npx.py)在原版 npx 调到 npm 时截取 argv 与警告，匹配 4,076 组输入。
- [命令构造](Vnpm/Exec/Command.lean)优先选择共用同一目标的第一个 bin，否则匹配无作用域包名。POSIX 单独引用命令名，PowerShell 整体编码，cmd 拒绝变量展开、双引号和控制字符。[8 条定理](Vnpm/Proofs/ExecCommand.lean)覆盖选中项来源、替换首参、单引号编码往返、版本和来源匹配。[差分](scripts/check_exec_command.py)在 run-script 边界检查 742 个成功和失败输入。这部分尚不覆盖子进程启动或 Windows 系统调用。

### P8 本地 exec 和 vnpx

- [vnpx](Vnpx.lean)改写参数后与 [vnpm](Main.lean)共用 Lean 入口。脚本的 npm_execpath 在两个程序同目录时都指向 vnpm。显式调用允许 `--ignore-scripts`，安装钩子另经审核，exec 不继承项目 package.json 的 allowScripts。子进程沿用 P8 的 Linux POSIX 执行边界。
- [查找](Vnpm/Runtime/Exec.lean)从工作区与根包自己的 bin、沿途 .bin、全局 bin、项目树、包清单和全局安装树选择命令。子进程在当前目录或选中工作区运行，项目清单提供事件环境。命令行调用、包名替换和自定义 shell 分开处理，数值退出码与信号走不同错误路径。
- [工具缓存](Vnpm/Runtime/ExecInstall.lean)以规范化目录或原始包请求排序，计算 SHA-512 前 16 个十六进制字符。写入 _npx 记录时保留原请求次序，命中时用磁盘清单重选 bin。仅工具安装覆盖 dry-run、package-lock-only、save 与全局位置，项目自身命令强制链接。外部目录的 bin 权限变更走 link 的显式目录授权与回滚路径。
- [并发锁](Vnpm/Runtime/CacheLock.lean)在读取、确认、安装与更新记录期间连续持有，启动最终命令前释放。原版分两次锁定。锁目录通过 [Linux 描述符](native/cache-lock.c)检查设备、inode 和纳秒时间戳，每秒续期，超过 60 秒才视为失效。检测到锁更换时不运行命令。信任内核调用与缓存父目录，未证明并发原子性，检查与删除之间仍有竞争窗口。异常退出可能留锁。
- [11 条定理](Vnpm/Proofs/ExecCache.lean)覆盖添加清单、命中时的 bin 来源、取消和询问条件、安装选项、锁时间和所有权判断。[差分](scripts/check_exec.py)用受限 PATH 和本地程序验证 718 个 exec 与 117 个 npx CLI 场景。对打包缓存保留原始索引，校验内容校验和及时间窗后只替换时间与相应校验和。非 ASCII 排序尚未对齐完整 ICU。注册表安装默认审计待 P10。

### P8 exec 来源、终端与并发

- [归档和注册表](scripts/check_exec_sources.py)分别匹配 79 个离线 CLI 和 304 个模拟注册表场景。覆盖 tar、目录、多包、别名、作用域、全局版本、已安装版本、缓存 bin 改名、完整性错误、授权来源和解包后发现 binding.gyp。注册表测试使用 `--no-audit`，逐请求比较方法、URL、头和体，另比较安装文件、权限与输出。
- P7 的 [bin 规范化](Vnpm/Install/BinLinks.lean)原先把队列中的旧清单写回，导致同时含 bin 和 binding.gyp 的包在项目锁与隐藏锁丢失 hasInstallScript。现仅用队列定位，更新树中的当前清单。[3 条定理](Vnpm/Proofs/BinLinks.lean)证明任意队列都保留 bin 以外字段及节点存在性，另有 24 个本地安装对照。
- [交互判定](Vnpm/Exec/Interaction.lean)覆盖固定版 ci-info 的通用和供应商环境变量及显式 `CI=false`。[4 条定理](Vnpm/Proofs/Interaction.lean)覆盖标志、优先级、禁用交互的充要条件与免询问。[差分](scripts/check_exec_tty.py)匹配 506 组环境与 114 个伪终端用例，标准输入接真实 PTY，输出流分别保留，未模拟终端编辑器。
- [并发验证](scripts/check_exec_lock.py)独立启动两个进程，在同一缓存中轮换 npm 与 vnpm。8 组过期锁接管、正常竞争与再次运行结果一致，含心跳、单次安装、完整输出和缓存快照。另有 3 个丢锁和 6 个缓存符号链接拒绝断言。显式请求经链接指向另一个目录时，原版可改写外部脚本权限，vnpm 拒绝此操作，另测 3 个差异。原版 libnpmexec TAP 结果见[上游地图](docs/UPSTREAM.md)。

### P8 外部初始化器

- [请求转换](Vnpm/Package/Init/External.lean)沿用 P3 的 create 包名语义，分别处理作用域、显式隐私参数和转发的参数。固定版 init 直接把扁平配置传给 libnpmexec，额外包取自 `packages`。字符串数组不会给安装钩子授予布尔许可，显式执行的初始化器仍能运行。
- [执行](Vnpm/Runtime/ExternalInit.lean)复用工具解析、安装锁和脚本环境，工作区按路径依次创建。在初始化器实际生成清单后注册成员，失败时保留此前的写入。与内置模板不同，这条路径不会自动安装根依赖。
- [5 条定理](Vnpm/Proofs/ExternalInit.lean)覆盖调用参数、拒绝输入、目录顺序、空列表和无隐式授权。[差分](scripts/check_external_init.py)匹配 495 个离线 CLI 场景与 108 个本地模拟注册表场景，包含未安装的工具、脚本失败、信号、部分成功和工作区写入。测试只运行自编写的程序。自定义 init-module 模板另行处理。

### P4 / P8 实际树中的项目扩展

- [加载器](Vnpm/Runtime/ExtensionModule.lean)在允许执行项目代码的根目录选择一个 CommonJS 或 ES 模块。用独立 Node 进程加载项目提供的函数，通过 JSON 传入私有清单副本、根目录和扩展点。会话内按完整性或来源与包标识缓存结果，包含无变化结果。原版和 vnpm 都在命中时返回首次变换的完整结果。缓存定理保证其受保护字段来自同一标识下的有效输入，不能据此推断磁盘上每份同标识清单都具有相同字段。扩展自己的输出与应答分开转发。移除预加载变量，跳过全局搜索路径，依赖源、工具安装缓存和全局安装目录均不提供执行入口。
- **仅在信任项目代码时启用**。Node、文件系统、加载期间路径与内容的稳定性均在证明之外。子进程仍能读写文件或启动其他进程。支持同步返回的 JSON 清单，原版同进程的 JS 对象原型、非 JSON 值、非文本控制台输出、进程状态与详细调试日志仍有差异。也不能用入口的真实路径检查约束模块自行导入的代码。
- [校验与合并](Vnpm/Package/Transform.lean)拒绝异步、字段篡改、非字符串规格与错误的 peer 元数据，按 UTF-16 顺序记录变动依赖。[实际扫描](Vnpm/Runtime/ActualTransform.lean)先执行模块，再应用声明式规则，最后重新建边与查找缺包。链接只复制变更来源，保留自己的清单。ls、explain 和 query 观察相应的图及登记顺序。隐藏锁与只读虚拟树不执行项目代码。
- [12 条变换定理](Vnpm/Proofs/Transform.lean)与[6 条节点定理](Vnpm/Proofs/ActualTransform.lean)覆盖成功校验、允许字段、缺失字段、变更来源、节点身份和解释字段。[数据对照](scripts/check_transform.py)匹配 1,308 组清单。[命令行对照](scripts/check_transform_cli.py)匹配 697 个场景，含作用域、模块格式、禁用开关、缓存、超长 Unicode 输入、链接、错误与别名。另验证 4 个差异，原版会沿符号链接运行根外模块，vnpm 在执行前以 ENPMEXTENSIONPATH 拒绝。

### P6 / P8 目标图中的项目扩展

- [过期判定](Vnpm/Resolver/ModuleRules.lean)比较项目摘要、锁定状态和启用选项。摘要变化时重新获取曾被变换的包，也用当前函数探测缺少来源记录的锁定清单。探测不写缓存，新的权威清单才进入正式变换。根、工作区、顶层目标和链接不参与该轮重算。若变换依赖锁里没有的字段，探测可能漏掉目标，与原版一样需要手动重建锁。
- [解析](Vnpm/Runtime/Resolve.lean)为探测、依赖和 peer 候选共用模块实例。变换先于声明式规则，候选获取失败与项目变换失败分别处理。即使请求来自可选依赖，非法扩展仍会终止解析。peer 组内先从虚拟包路径尝试相对 tarball，放置后再按来源预取。工作区文件仅报告警告。
- [安装](Vnpm/Runtime/Reify.lean)复用去重阶段的实际树，处理严格审核、prune 和仅写锁时不同的加载顺序。项目锁记录 npmExtensionHash，发生修复的节点携带 npmExtensionApplied。禁用变换复用锁定状态，ci 独立检查原始字节摘要。脚本能修改自身、清单或其他进程可见的文件，不保证任意并发副作用相同。
- [11 条定理](Vnpm/Proofs/ModuleRules.lean)检查失效条件、旧值保持、候选拒绝、规则执行顺序与放置后来源。[差分](scripts/check_module_install.py)匹配 580 个本地和 112 个模拟注册表场景，模拟端按 TCP 接受顺序记录请求。另有 8 个差异，原版并发加载两个树，已安装清单变换失败时可留下正在解包的随机临时目录。vnpm 先停止，独立检查完整项目未变、原始输出、退出码、临时内容，记录在 `.lake/build/rejected-extension-raw`。
- [连续命令](scripts/check_module_cycle.py)对照 80 步，覆盖两种模块格式、hoisted 与 linked、新增、禁用、更改、移除、过期 ci、隐藏锁和来源显示。linked 对本地 tarball 的磁盘 ls 报 ELSPROBLEMS，虚拟锁读取成功，两种结果分别验证。实际注册表、用户账号与任意第三方 JS 均不在测试范围内。

### P9 归档清单与摘要

- [tar 读取器](Vnpm/Archive/Tar.lean)共用头部、PAX、GNU 长路径及字节边界检查。只读[清单](Vnpm/Archive/Contents.lean)保留目录与链接，解包仍跳过链接。[摘要](Vnpm/Runtime/Contents.lean)从原始归档计算 SHA-1 与 SHA-512，沿用 P5 的 gzip 和摘要后端及 512 MiB 限制。只按展示名和目录前缀生成捆绑依赖列表，不把清单条目用于写入。
- [8 条定理](Vnpm/Proofs/Contents.lean)证明成功目的文件仅一个合法路径分量、名称与版本中的目录分隔符已处理、排序保留条目、总长、计数和捆绑来源。[411 组对照](scripts/check_contents.py)核对上游 lib/utils/tar.js 的完整 JSON 字符串，包括键序、权限、大小、摘要、目录、符号链接、同名作用域和数字排序。英文排序覆盖可打印 ASCII 和数字段，完整 Unicode ICU 次序待补。[文字日志](Vnpm/CLI/TarLog.lean)随命令验证。

### P9 本地 pack

- [参数和写入决策](Vnpm/Archive/PackPlan.lean)与[命令实现](Vnpm/Runtime/PackCommand.lean)先验证所有清单，之后逐个重读。工作区可替换点号参数，按根目录到父目录继承忽略规则。只拒绝被根捆绑且受到覆盖的非根节点，列出所有名称。前台脚本默认打开。prepack 后重读准备脚本，prepare 后重读清单和磁盘树，postpack 使用户指定包的原清单及实际制品的来源和摘要。显示仍用预检标识。
- `--dry-run` 保留打包脚本和内容缓存效果，跳过目标文件。显式 `--ignore-scripts` 关闭脚本。postpack 失败前已写出的文件仍保留。多包输出延后，按通知调用参数去重。对上游 files 无法迭代或条目非字符串导致的异步失败保留退出状态和日志，并在内部记录 EINVALIDPACKLIST。
- [写入](Vnpm/Runtime/PackOutput.lean)使用同目录排他暂存和重命名，假定目录和目标在检查后保持稳定。已有普通文件保留 rwx 位，硬链接的其他名称仍指向旧内容，所有者及扩展属性不保证保留。[8 条定理](Vnpm/Proofs/PackPlan.lean)检查工作区参数、预检标识、冲突节点的充要条件、脚本开关与写入条件。
- [1,174 个离线 CLI 场景](scripts/check_pack.py)核对两个输出流、退出、权限、归档字节、脚本及缓存，索引只对时间和相关校验和按 P5 规则归一化。另测 12 项差异。上游写入符号链接目标，vnpm 对最终文件或父目录链接报 EPACKUNSAFE。npm 的打包树读取会忽略禁用扩展的选项，vnpm 按 P8 顺序遵循 `--ignore-extension`、`--ignore-scripts`，只对用户选中的本地目录启用项目代码。

### P9 pack 来源与互操作

- [来源选择](Vnpm/Archive/PackSource.lean)和[8 条定理](Vnpm/Proofs/PackSource.lean)检查别名取实际目标、发布时间例外对所有配置层的影响、注册表只能指向远程归档、不能切换本地文件以及声明摘要的传递。调用带验证的 P5 下载路径。只读本地 Git 继续使用对象存储，尚不运行 Git 依赖准备脚本。
- [注册表差分](scripts/check_pack_registry.py)的 255 个固定条件用例核对请求头与顺序、缓存、输出和文件。另 36 个相对发布时间用例按各自起止时间减去七天，验证诊断中的本地截止秒后只替换该时间，原始流存于 .lake/build/pack_registry-raw。54 个本地 Git 场景中，上游退出时偶有 git-clone 临时目录残留，按 P5 单独检查完整增量并保存，逐轮报告，不计入全量相等。
- 分开验证 10 个差异。注册表的 4 个非远程来源和 4 个无法识别的摘要在 vnpm 被拒绝，不再读取文件、查找其他包、写缓存或交付制品。2 次被 Landlock 阻止的连接，上游显示 EACCES 和 Node 调用栈，curl 后端按连接失败显示 ECONNREFUSED。两边均无后续请求。
- [80 步往返](scripts/check_pack_cycle.py)在 npm、vnpm 和交替运行的两种顺序下，逐步比对打包、复制归档、安装、ci 和已安装目录打包，检查作用域、bin、捆绑及去除补丁元数据。

### P9 注册表写请求

- [写入调度](Vnpm/Registry/Submit.lean)为 PUT、POST、DELETE 和 PATCH 单独检查预演、离线、来源与路径前缀。没有许可就不调用底层传输。跟随重定向时仍须位于同一注册表目录并维持凭据及证书作用域。303 和 POST 的 301、302 改用 GET。POST 不自动重试。成功或重定向后只移除当前写入 URL 的响应索引，保留其他键共享的内容。
- [客户端](Vnpm/Runtime/Submit.lean)延用 P5 的 curl、代理和证书接口。请求头走标准输入，二进制体通过 [Linux memfd](native/payload.c)封存，子进程打开 /proc 中的只读描述符路径，结束后关闭。依赖同一用户进程的 procfs 权限、内核文件封印和 curl 的字节传输，这些均为 I/O 信任边界。未将身份材料写入命令行或项目临时目录。
- [12 条定理](Vnpm/Proofs/Submit.lean)包含实际 Client.submit 预演与离线不发送、路径限制、POST 重试、缓存失效和跳转授权。[106 组回环序列](scripts/check_submit.py)对照 npm-registry-fetch 的请求、重试次数、重定向、缓存读回、字节（含大于 1 MiB 的二进制体）和响应。另验证 12 个预演、离线和跨作用域阻断结果。测试进程树由 Landlock 限定临时服务端口。

### P9 弃用与撤销

- [命令](Vnpm/Commands/Deprecate.lean)按包作用域读取带 write=true 的完整元数据，使用[选择和变换函数](Vnpm/Registry/Deprecate.lean)分别做宽松范围校验、包含预发行版本的严格匹配。撤销写入空串。遇到无匹配、预演或版本对象错误时不提交修改。写请求和通知共用[注册表命令接口](Vnpm/Runtime/RegistryAPI.lean)。
- [10 条定理](Vnpm/Proofs/Deprecate.lean)覆盖版本键和顺序、匹配列表、对象仅改 deprecated 字段、空值错误、顶层字段保留和 PUT 的触发条件与请求体。[536 个回环场景](scripts/check_deprecate.py)逐字比对读写、通知、冲突、权限、非交互 OTP、作用域镜像和异常元数据。另验证 6 个离线差异，npm 在空缓存下仍发 GET 并在非预演时 PUT，vnpm 按 P5 离线策略返回 ENOTCACHED，未发请求。

### P9 分发标签

- [dist-tag](Vnpm/Commands/DistTag.lean)支持列表、添加、移除及别名。区分当前项目和工作区的点号参数，逐成员打印，记录失败并继续。按 UTF-16 排序完整行，清除 _etag，复现列表异常时的[包规格诊断](Vnpm/CLI/SpecLog.lean)，敏感 URL 做脱敏。
- [标签操作](Vnpm/Registry/DistTag.lean)和[9 条定理](Vnpm/Proofs/DistTag.lean)涵盖工作区条件、标签集合、行排列、拒绝 SemVer 范围、相同值免写、缺失拒删、PUT 字节、DELETE 和路径检查。预演继续使用 P9 不发送定理。
- [748 个回环场景](scripts/check_dist_tag.py)核对请求、错误、作用域和工作区。另验证 9 个差异。6 个预演中上游仍会写，vnpm 仅 GET 并按日志级别提示。3 个空、点或双点标签会被 URL 解析为集合或父路径，vnpm 以 EINVALIDTAGNAME 拒绝写入。CI 令牌交换单独处理。

### P8 / P9 CI 身份标识

- 从固定副本的 ci-info [生成](scripts/ci_data.py)有序的 53 项[平台表](Vnpm/Config/Vendors.lean)，保留[许可证](docs/ci-info-LICENSE)。[平台选择](Vnpm/Config/CI.lean)按最后一个满足条件的平台生成 HTTP 和生命周期的 user-agent，并保留独立的 Actions、GitLab 和 CircleCI 标志。显式 CI=false 禁用全部识别。[4 条定理](Vnpm/Proofs/CI.lean)检查退出、匹配依据、优先顺序和无匹配。
- [506 组 CI 布尔值和 548 组标识及平台标志](scripts/check_exec_tty.py)对照 ci-info 与上游配置 flatten。覆盖 GitHub 托管、自管、企业和无效服务器。新增[27 个受控脚本场景](scripts/check_run.py)核对实际子进程环境。

### P9 CI 令牌交换

- [交换逻辑](Vnpm/Registry/Oidc.lean)和[传输](Vnpm/Runtime/Oidc.lean)识别 GitHub Actions、GitLab、CircleCI。优先使用环境指定的 ID 令牌，GitHub 也可通过独立请求取得。交换结果只替换当前包使用的客户端 CLI 授权项。每次从原始配置开始，失败保留回退凭据。身份请求不附加 npm 授权头或证书，两个响应都不缓存，不跟随重定向。依赖受信任的 CI 环境、代理与证书配置。
- [11 条定理](Vnpm/Proofs/Oidc.lean)涵盖来源、CI=false、令牌优先级、授权头唯一性、有效响应、回退、非 CLI 层和其他配置键保留，以及预演或离线无请求。[372 个回环场景](scripts/check_oidc.py)使用虚构身份检查 dist-tag 每步请求，包括工作区混合成功与失败。
- 另验证 12 项差异。上游在离线或预演时也可能 POST，注册表子目录会被绝对交换路径丢弃，同源跳转可携带身份材料。vnpm 只在非预演且非离线时向受信任配置（排除项目配置和发布清单）也选中的同一注册表根目录交换。仅支持 HTTPS 或数字回环 HTTP，拒绝交换端点和身份端点跳转。CI 声明触发的来源证明属于发布步骤。

### P9 注册表发布元数据

- [发布构造](Vnpm/Registry/Publish.lean)处理私有包和根项目扩展拒绝、名称与版本、访问级别、标签、摘要、二进制附件及镜像 URL，去除版本元数据上的 patchedDependencies。注册表附件保留作用域斜杠，只作 JSON 键，目录归档的本地路径策略不变。
- [12 条定理](Vnpm/Proofs/Publish.lean)检查拒绝路径、合法版本与名称、受限访问、发布对象不含项目策略和补丁映射、摘要与实际附件数据传递、PUT/POST 目标和预演无请求。摘要算法结果仍依赖 P5 的测量接口。
- [276 组数据对照](scripts/check_publish.py)用独立 JS 进程截取 libnpmpublish 调用 npm-registry-fetch 时的原始参数。两个进程均禁止对外 TCP，逐字比较方法、端点、JSON 字节或错误。真实命令下的归档、请求和生命周期另测。

### P9 目录发布清单

- [准备逻辑](Vnpm/Package/PublishManifest.lean)先复用 pkg fix 再应用发布规范化，保留清单字段插入顺序。单独记录修正说明和可执行文件缺失、内置模块冲突警告。合并自动发现的 README、AUTHORS、手册页、类型声明、二进制入口、原生绑定和 Git 提交。仅在内存生成结果。
- [目录读取](Vnpm/Runtime/PublishManifest.lean)从选中的包根读取，依赖检查和读取之间目录不被替换。README、AUTHORS 和 Git 值不跟随符号链接，Git 引用必须在 refs 之下。未展开 Git 工作树的 .git 指向文件或任意多层符号引用。[9 条定理](Vnpm/Proofs/PublishManifest.lean)检查 README 选择、类型声明补入和已有字段保留、Git 路径及拒绝非法路径时无文件读取。
- [186 组元数据对照](scripts/check_publish_manifest.py)逐字检查最终 JSON、修正清单、警告、错误及源目录快照。另验 6 项差异，npm 通过 README、AUTHORS、Git 文件链接或越界引用读取到目录外的标记，vnpm 省略这些来源。

### P9 发布入口和版本策略

- [命令](Vnpm/Commands/Publish.lean)支持 publish 与 stage publish。合并两次读取的清单配置，显式 CLI 选项优先。打印所请求的标签，允许最终清单设置实际分发标签。按目标注册表目录检查授权，普通发布 PUT、暂存 POST。JSON 只列出已完成的提交及返回的暂存标识。预演保留本地打包和注册表历史查询，不发起写或身份交换。启用来源证明时先拒绝无证明写入，后续接入提供方。
- [版本策略](Vnpm/Registry/ReleaseCheck.lean)过滤预发布和已弃用项。沿用原版的历史查询失败语义，服务器仍需检查冲突。无 force 时拒绝稳定版重复发布，默认标签还要求候选版本比可见稳定版本都高。清单只可调整注册表、标签、访问级别和来源证明设置，不能提供发布凭据或覆盖预演、离线、脚本与传输保护。
- [10 条定理](Vnpm/Proofs/ReleaseCheck.lean)检查预发布、弃用、拒绝覆盖、默认标签版本递增、显式标签和配置保护。[796 个差分](scripts/check_publish_cli.py)核对完整上传字节、请求顺序、状态、文件和输出。另核对 8 项离线差异，原版仍发 PUT 或 POST，vnpm 返回 ENOTCACHED 且没有请求。所有测试凭据为合成字符串，测试进程只可连接本机临时服务。

### P9 工作区、脚本和发布来源

- [发布命令](Vnpm/Commands/Publish.lean)依次执行 prepublishOnly、打包的三步脚本、提交、publish、postpublish。显式目录之外不运行这些发布钩子。预演仍执行目录脚本，除非指定 ignore-scripts。工作区按顺序处理并跳过明确私有的成员。JSON 缓冲与脚本会话共享，前台脚本结束后先输出已成功的包，即使随后还要报告脚本错误。
- [归档清单](Vnpm/Archive/Publication.lean)只从包内已校验的条目读取 README、作者、声明、手册和可执行入口，不落盘解包。注册表清单两次请求完整格式。可以复用匹配可信摘要的本地缓存。直接 URL 的本地测量值不作为对外声明，仍逐次检查。[运行时](Vnpm/Runtime/Publication.lean)上传前再查一次实际包内的清单。[6 条定理](Vnpm/Proofs/Publication.lean)覆盖条目与数据来源、清单解码、重复清单拒绝、成功时唯一可发布的清单以及私有或含项目策略的包不进入附件构造。归档解压、摘要测量和文件读取仍是外部边界。
- [1,005 个对照](scripts/check_publish_sources.py)覆盖脚本改写与失败、工作区、显式包、授权、归档、直链和注册表缓存。另有 14 个单列差异。每种命令均拒绝脚本在包里留下的 private、packageExtensions、重复清单和 3 种跨请求字节变化。另 1 种短暂变化在重新获取并验证后上传原内容，原版上传变化的内容。这里没有禁止正常生命周期脚本改变最终发布版本。

### P9 SLSA 声明和主体核对

- [构造与核对](Vnpm/Registry/Provenance.lean)使用 P3 的包 URL 和压缩包 SHA-512 十六进制值构造主体。根据 CI 环境生成 GitHub Actions 的 SLSA v1 或 GitLab v0.2 声明。[生成器](scripts/provenance_data.py)固定 53 个平台显示名和 GitLab 的 76 个参数及顺序。参数按清单逐键读取，签名和 npm 身份令牌不在其中。环境字段本身由 CI 提供，未检查任意字段值中是否包含秘密。
- 外部材料要求 DSSE payload 解析后只有一个主体，名称、摘要必须都相等。这只核对主体，后续必须对同一材料执行签名与日志验证。[11 条定理](Vnpm/Proofs/Provenance.lean)检查包 URL 和摘要来自所传入的发布对象与测量、单一主体、环境字段来源、CI=false、成功核对的必要条件、UTF-16 附件长度及其他附件不变。
- [280 组原版数据对照](scripts/check_provenance.py)在禁止对外 TCP 的独立进程中截取签名前的请求字节，抵达验签调用即停止。包含上游发布 fixtures、无主体、多主体、错名、错摘要和解析失败。此处没有将外部验签计为 Lean 证明。

### P9 Sigstore 运行边界

- 在仓库根运行 `python3 scripts/sigstore_runtime.py`，在可执行文件上一级安装根的 `lib/vnpm-sigstore` 生成 Sigstore 5.0.0 所需的 49 个独立依赖（含自身和许可证）。从同一固定 Git 对象提取，不启动 npm 或包脚本，不覆盖异版安装。未安装不影响普通命令。签名和验签都需要这一依赖。库使用的传输与密码实现属于信任边界。
- [运行接口](Vnpm/Runtime/Sigstore.lean)信任安装根和 Node 可执行文件，不加载项目模块。每次调用先核对运行文件树摘要，禁用全局查找和环境继承。身份令牌只经标准输入交给服务适配器，诊断只取错误代码。签名结果必须是请求的类型和精确字节。验签使用库的正常 TUF 信任策略。[4 条定理](Vnpm/Proofs/Sigstore.lean)检查协议的拒绝路径、签名请求字段和返回字节对应。没有形式化宣称签名、证书、透明日志或摘要算法可信。
- [离线互操作](scripts/check_sigstore.py)禁用外部 TCP，仅在独立探针中用固定库自带的可信根和原始验证器。3 份上游 SLSA 材料验证通过，追加单字节的 3 份均报 TLOG_BODY_ERROR。libnpmpublish 的 valid-bundle 与 invalid-signature-bundle 在此根下先报 TIMESTAMP_ERROR，不记为验签成功。另测运行库缺失或混入文件时拒绝调用。没有请求真实签名服务或在线更新信任元数据。发布路径不使用该探针。

### P9 发布来源证明接线

- [选择策略](Vnpm/Registry/Attestation.lean)和[运行入口](Vnpm/Runtime/Attestation.lean)同时用于 `publish` 与 `stage publish`。预演不索取签名，离线不调用签名服务。CI 交换成功后只把未验签的身份声明用作追加公开性查询的提示。显式文件优先，普通发布不加载签名库。GitHub 签名身份请求单独使用 sigstore audience 和 CI 授权，不携带注册表认证、不跟随重定向。
- [10 条定理](Vnpm/Proofs/Attestation.lean)覆盖选择、预演、离线、公开仓库声明、签名身份请求和验签结果。提供文件时先核对包名和制品摘要，同一材料交给验签库，拒绝时不构造附件。文件检查假设读取时无并发路径替换，拒绝符号链接和项目配置指向项目外的文件。
- [798 个命令行对照](scripts/check_publish_provenance.py)同时检查上传请求、可见性、错误、预演和 CI 凭据路径。另测 12 个文件拒绝差异和 10 个身份、运行库缺失与离线拒绝。外部 TCP 被禁止，未向真实服务索取身份、签名、发布或更新 TUF。真实在线成功路径仍待受控集成验证。

### P9 撤销发布

- [命令](Vnpm/Commands/Unpublish.lean)支持显式版本、强制整包删除、本地包、工作区、同名 publishConfig 和预演。先读版本列表，真正写入前再取完整文档。只删一个版本时保留其他版本，移除指向它的分发标签，必要时按宽松 SemVer 重算 latest，再以新查得的修订号删除 tarball。PUT 成功、后续失败时注册表可能已部分变更。
- [策略](Vnpm/Registry/Unpublish.lean)及[14 条定理](Vnpm/Proofs/Unpublish.lean)包含整包删除需要 force、预演、最后版本保护、目标消失时不扩大删除范围、其他版本不变、去除旧附件和修订记录、正常标识符下选出的最大值、归档候选路径与删除前确认。仅接受包自身两种常规命名方式与选择的注册表路径，不根据 CDN 地址更换主机。
- [命令回归](scripts/check_unpublish.py)含 894 个逐项对照和 38 个独立差异检查。npm 在缺修订号、二次读取为空或只剩目标版本、确认结果仍含目标等情形可能扩大删除范围。vnpm 拒绝这些操作以及无关 tarball、重定向写和离线联网。作用域注册表带子路径时只加一次前缀，npm 在 6 个用例中重复拼接。账户关联的命令补全随 P10 接入。

### P9 暂存包查询和决策

- [命令](Vnpm/Commands/Stage.lean)接入 stage list、view、approve、reject。按 100 条分页，保持返回顺序和额外属性，区分空页、总数已达到和未知总数。列表仅接受包名，详情和变更都检查完整 UUID。批准与拒绝使用无请求体的 POST 和 DELETE，拒绝重定向。显式 OTP 和非交互挑战已覆盖，交互重试随账户阶段处理。
- [10 条定理](Vnpm/Proofs/Stage.lean)约束 UUID 形状与路径、变更目标和动作、预演无写、分页停止和继续时的进展。[740 个 CLI 对照](scripts/check_stage.py)检查参数、路径、分页、认证头和 JSON/文本显示。另测 16 个差异，npm 的 approve 和 reject 在 dry-run 或 offline 仍提交写请求，vnpm 预演不发出批准或拒绝、离线报 ENOTCACHED。

### P9 暂存包下载和跨命令流程

- [归档核对](Vnpm/Archive/StageDownload.lean)要求精确的 `package/package.json`，拒绝歧义。[下载](Vnpm/Runtime/StageDownload.lean)报告实际压缩字节的摘要，文件名包含 UUID，当前目录单分量写入，拒绝写符号链接。沿用 pack 的有界解压和稳定父目录假设。与上游一样，`stage download --dry-run` 仍会保存本地文件。
- [7 条定理](Vnpm/Proofs/StageDownload.lean)涵盖唯一清单、原始字节与检查结果、摘要参数、文件名和路径。[270 个 CLI 对照](scripts/check_stage_download.py)包含 gzip 失败、缺包名、缺版本、目录冲突、权限和失败时的 JSON 合并，另测 12 个目标与清单拒绝差异。
- [联调](scripts/check_stage_cycle.py)让两种实现独立和交替操作同一个临时项目以及有状态模拟注册表。两种包名、四种运行次序、每次 16 步，共 128 步，覆盖预演、暂存、查询、下载、批准、改标签、弃用和撤销、删除版本、重新暂存和拒绝。核对每一步请求、退出码、双流和文件，复算附件摘要。将已验证时间和校验和的原始 pacote 缓存条目存入 `.lake/build/stage-cycle-raw`，只归一这些字段。

### P10.1 账户身份与缓存隔离

- [账户解析](Vnpm/Registry/Account.lean)依照 `getCredentialsByURI` 的精确地址选取令牌、用户名与密码、组合凭据或证书。[身份查询](Vnpm/Runtime/Identity.lean)本地取用户名，令牌与证书向 `/-/whoami` 查询。发布预检复用同一份解析逻辑。真正的 HTTP 头仍按目标 URL 的路径逐级匹配。
- [10 条定理](Vnpm/Proofs/Account.lean)覆盖作用域、方法顺序、查询条件、读次数和关闭缓存。[596 个对照](scripts/check_whoami.py)检查成功、缺少凭据、服务端错误、不同层次与无效响应，另测 6 个脱敏与缓存差异。带口令 URL 的 JSON 用户名在 vnpm 中同样脱敏。身份请求禁用共享缓存，响应中的通知按无缓存路径显示。
- 同一临时缓存先后使用两个虚构令牌。模拟注册表允许公开缓存 300 秒时，上游只查询一次，两次均返回第一个用户名。vnpm 核对两次请求各自携带对应令牌、返回各自身份、没有留下缓存文件。独立导出副本中 `libnpmaccess`、`libnpmorg`、`libnpmteam` 三个上游工作区的原测与覆盖率检查均通过，仅作基线。

### P10.2 注销和定向清理

- [判定](Vnpm/Registry/Logout.lean)追踪优先级和配置文件来源。令牌调用单个 DELETE，用户名和密码本地注销。保留组合 `_auth` 或仅证书返回 `ENEEDAUTH` 的上游行为。[执行](Vnpm/Commands/Logout.lean)校验目标和原文，远端成功后再从对应配置层清除作用域及凭据。保存采用同目录临时文件，需父目录稳定。服务端撤销和本地保存无法跨系统原子化，若后者失败，磁盘可能保留已失效令牌。
- [11 条定理](Vnpm/Proofs/Logout.lean)覆盖清理集合和保留项、来源、传输和令牌作用域、预演及撤销后的控制流。[863 个对照](scripts/check_logout.py)含编码、来源、请求体、模式位和认证挑战，另测 51 个差异。原版在预演和离线仍会撤销令牌，错误文本可能包含令牌，路径中的点段可能改变目标。vnpm 拒绝预演写入、离线联网、继承或冲突的令牌、重定向、符号链接及点段，限制传输为 HTTPS 或显式回环地址。仅呈现固定错误和已知挑战。含剩余敏感字段的配置保存为 0600，上游项目和全局文件写为 0666。

### P10.3 组织角色和团队

- [组织与团队](Vnpm/Registry/Membership.lean)区分角色和操作，分段转义路径，按响应生成组织名册和排序后的团队列表。[命令](Vnpm/Commands/Membership.lean)在删除组织成员后重新读名册，区分 JSON、表格、静默和普通输出。团队写请求按实体设置 `npm-scope`。两类名册都禁用共享缓存。列表读取使用完整 JSON，空流兼容上游。截断 JSON 的部分事件及复杂流解析错误仍有差异，交互式多因素认证单独推进。
- [13 条定理](Vnpm/Proofs/Membership.lean)覆盖角色、请求体、删除后重新读取、筛选精度、预演、目标和重复项。[1194 个 CLI 对照](scripts/check_membership.py)涵盖参数、名册、响应、格式和服务端错误。交替使用两个客户端在模拟注册表完成角色设置、加入和移除成员、解散团队，4 轮共 72 步，核对最终名册。
- 另有 72 个独立检查。vnpm 拒绝空路径分量和点段，保留缺少团队参数时的错误码，不生成原版 JS 栈。预演和离线不写注册表。预演不会显示成功写入。

### P10.4 包权限

- [权限请求](Vnpm/Registry/Access.lean)包括可见性、发布多因素认证、授权与撤销、协作者与包列表。[命令](Vnpm/Commands/Access.lean)在包名缺省时按子命令读取本地清单，账号缺省时查询身份。仅列表遇到 404 时回退到用户端点。文本按英文顺序显示符合筛选条件的项，JSON 和上游一样输出全部项。排序沿用现有 ASCII 近似。
- 写操作按包和团队作用域查找注册表，但上游可见性回读按默认注册表。展示查询的实际结果，可能不同于刚提交的值。账户和协作者读取不写共享缓存。
- [12 条定理](Vnpm/Proofs/Access.lean)覆盖授权体、权限等级、自动化令牌策略、作用域、预演和异常分支。[1194 个对照](scripts/check_access.py)之外另测 54 个差异，覆盖缺失团队或包名、额外冒号、点段及预演和离线拒绝。上游可能发往 `undefined` 或省略包名，vnpm 在写入前拒绝。

### P10.5 维护者和账户补全

- [维护者策略](Vnpm/Registry/Owner.lean)只添加请求用户的姓名和邮箱。按姓名删除所有匹配记录，保留其余记录、次序和扩展字段，拒绝移除最后一人。重复添加或移除不存在的用户不写入。[修改命令](Vnpm/Commands/Owner.lean)不使用共享缓存作为修改依据，核对请求身份、包标识和有效修订号后仅向原注册表 PUT。并发修改的最终冲突判断依赖服务端修订检查。
- [补全](Vnpm/Runtime/AccountCompletion.lean)沿用命令失败时不给出候选项的上游约定。维护者取当前包的名册。撤销发布先查账号和包名，只有按非空输入筛选到唯一有效包时才读版本。补全阶段不能通过输入禁用已启用的离线模式。
- [16 条定理](Vnpm/Proofs/Owner.lean)覆盖名单保留、非空、身份绑定、提交内容、重定向、离线和补全查询。[919 个 CLI 对照和 192 个补全对照](scripts/check_owner.py)包含工作区与失败返回，另测 39 个预演、重定向、身份、无效名单和修订号差异。修改限于具名注册表包，拒绝通过别名或文件作写目标。

### P10.6 可信发布方

- [命令选项](Vnpm/CLI/Definitions.lean)使用子命令的定义表重新扫描原始参数。拒绝混用别名并保留重复的 CircleCI 上下文。GitLab 帮助提到的 `--repo` 与 `--repository` 实际不在该命令定义中，行为对齐上游的未知参数错误。
- [信任策略](Vnpm/Registry/Trust.lean)构造 GitHub Actions、GitLab CI/CD 和 CircleCI 约束。区分发布和暂存授权，预演只输出配置。创建时只接受显式 CLI 同意或交互确认，拒绝项目配置代为同意。限定写入的包名、路径和撤销目标，禁止凭据随重定向转发。展示公开标识符时仍屏蔽口令和 npm 令牌。交互式二次认证后续接入。
- [15 条定理](Vnpm/Proofs/Trust.lean)覆盖权限、提交条件、请求字段和撤销范围。[1,079 个 CLI 对照与 135 次终端输入](scripts/check_trust.py)检查请求、文件和输出，确认前无网络请求。另有 36 个离线、重定向、标识符和授权差异独立验证。

### P10.7 终端二次认证

- [一次性密码策略](Vnpm/Registry/Mfa.lean)只允许同一请求的 401 挑战，要求交互终端、非预演、在线、HTTPS 或数字回环，并匹配独立于项目的注册表路径。首个请求的 CLI 选项和配置文件不变。仅为重试临时设置验证码，确认失败不再追问。[10 条定理](Vnpm/Proofs/Mfa.lean)覆盖验证码格式、授权来源、请求条件、拒绝分支、单次调用、配置隔离与隐藏回显。
- [交互路径](Vnpm/Runtime/Mfa.lean)覆盖组织、团队、权限、维护者、可信发布和制品变更。撤销发布重新读包后按新修订号重新判断。暂存上传推迟到批准或拒绝时才可询问。网页挑战将随登录协议接入。组织移除后的名册查询若单独受挑战，只重试查询，不再次移除。
- [终端边界](native/terminal.c)仅提供 Linux termios、信号和 poll/read。[Lean 读取器](Vnpm/Runtime/Terminal.lean)负责提示、输入、退格、取消与恢复。依赖独占标准输入、内核终端语义和可恢复的信号，未实现 readline 全部编辑键或宽字符光标宽度。不能保证 SIGKILL 或掉电恢复。
- [285 个双终端对照](scripts/check_mfa.py)比较原始终端字节、诊断、退出、文件和 HTTP，包括回退码、无效输入、取消、权限拒绝和第二次挑战。打包缓存保留原件并沿用校验时间窗后替换时间和校验和的规则。另实测 5 种中断信号均恢复终端属性，未重试请求。

### P10.8 账户登录

- [登录命令](Vnpm/Commands/Login.lean)按显式注册表、作用域和默认配置选择目标。网页方式提交空对象，按 202 和 `retry-after` 轮询。将上游规范域名改写到选定代理及子目录，保留查询串。终端可按回车打开页面，远端先完成则结束询问。网页接口返回 400 至 500 时回退到传统方式。后者支持默认用户名和隐藏密码、409 后重读、原日期和角色复用、精确修订路径 Basic 认证、单次验证码重试。
- [登录数据和配置](Vnpm/Registry/Login.lean)及[网页协议](Vnpm/Registry/WebAuth.lean)由 [15 条定理](Vnpm/Proofs/Login.lean)覆盖，检查目标来源、凭据读回、禁止写入的条件、身份和修订号、保留字段、授权配置、轮询范围和响应状态。登录前及保存前[检查用户文件](Vnpm/Runtime/AccountFile.lean)和祖先，核对字节，沿用原子替换与 0600 权限。依赖操作期间父目录可信，未提供跨进程比较并交换。终端取消可停止后续轮询，正在进行的传输仍需返回或超时。
- [登录回归](scripts/check_login.py)对照 820 个非交互场景、320 个传统登录会话和 56 个浏览器终端会话。浏览器使用受控本地替身。原始 PUT 和时间窗保留在构建目录，验证毫秒 UTC 时间、请求长度和 409 重试日期后，仅替换日期。另有 78 个独立保护检查。预演和离线时 npm 仍可请求和保存凭据，vnpm 不发请求。拒绝项目更改登录目标、扩大授权路径、重定向、跨范围轮询、异常身份和修订号、可展开的令牌、符号链接和过期配置。标准输出重定向时仍抑制密码回显，遮蔽服务器在诊断或通知中原样回传的秘密。未连接真实登录服务。

### P10.9 网页二次认证

- [网页挑战](Vnpm/Registry/WebMfa.lean)复用登录的终端交互和轮询器。[6 条定理](Vnpm/Proofs/WebMfa.lean)覆盖原始 401、有效注册表、同源、全部匹配的路径约束、地址不重写与禁用缓存。若主机根和子目录都受信，子目录发起的挑战必须在子目录内轮询。只在交互式终端询问。非交互退出提供文本和 JSON 验证说明。重用 P10.7 的单次重试，令牌只在内存中使用。
- [网页验证差分](scripts/check_web_mfa.py)匹配 368 个命令与终端场景、24 个传统登录和 36 个发布或撤销发布流程。包括非交互说明、回车打开、取消、重复 401、响应格式错误、先禁用浏览器再合并 JSON、重读清单和暂存免提示。另有 28 个独立拒绝检查，覆盖带凭据的页面、作用域越界、重定向、非法令牌及含歧义的路径。
- 另有 24 个 `dist-tag` 差异，原版将写入选项传给网页验证器，轮询会向 `doneUrl` 发 PUT 和标签值，或 DELETE。vnpm 固定使用无请求体的 GET，只对原标签地址重试写入。对两边分别核对完整的四个请求、退出码、文件和输出。

### P10.10 令牌管理

- [令牌命令](Vnpm/Commands/Token.lean)按账户注册表读取全部分页。游标必须仍指向同一集合，拒绝重复地址。采用最短可区分的 ID，起始长度为 6，找不到更短前缀时保留完整键。批量撤销先解析所有参数，接受唯一键前缀和以服务端给出的非空令牌提示开头的值。只允许安全的单个路径分量。验证后顺序发送删除请求，已获确认的撤销无法在后续传输失败时回滚。
- [令牌创建](Vnpm/Registry/TokenCreate.lean)实现逐项权限、有效期、名称、包、组织、作用域与 [IPv4 CIDR](Vnpm/Data/Cidr.lean) 校验。只对直接发布授权告警。请求使用隐藏密码提示或显式设置，不允许项目更换账户注册表或指定创建参数。创建成功时仿照 npm 在普通文本中显示新令牌一次。JSON 和制表符输出沿用 npm 令牌及 UUID 掩码，不输出返回的密码字段。
- [22 条定理](Vnpm/Proofs/Token.lean)覆盖 CIDR 数值上界与标准拼写、同集合游标、最短前缀、歧义和令牌值、参数和目标逐项对应、拒绝时无删除、请求顺序、权限来源及输出过滤。密钥按字符串处理，短 ID 的长度假设服务端标识符为 ASCII，非 BMP 字符的 JS 截断兼容性未验证。
- [命令和数据对照](scripts/check_token.py)含 439 组前缀、8,338 组 CIDR、904 个列表与撤销、594 个创建及 156 个终端会话。另检查 12 个私有缓存与通知差异、69 个路径、隐私和权限差异。原版可在离线或预演时创建令牌，在预演时删除令牌。vnpm 禁止此类写入，拒绝越界、重定向和循环分页。[账户切换与交替调用](scripts/check_account_cycle.py)使用同一临时目录，验证缓存不混用，56 步覆盖两套程序轮流登录、创建、撤销和注销。原版显式可缓存的列表可跨账户复用，vnpm 始终重新查询。全部凭据均为测试占位数据。

### P10.11 账户资料和密码确认

- [资料命令](Vnpm/Commands/Profile.lean)从不可缓存的账户端点查询。支持按列、制表符、JSON 和额外字段，区分验证状态和待启用的二次认证。更新前重读，只发送白名单内的字段，空串写为 `null`。密码操作拒绝命令行上的明文参数，在隐藏输入中比较两次新密码，再携带旧密码请求授权。
- [12 条定理](Vnpm/Proofs/Profile.lean)覆盖命令语法、确认、字段来源与保留、禁止复用或输出密码、隐藏敏感字段、离线与预演无动作，以及提交的参数。遮蔽仅覆盖约定字段和可识别的凭据形状，无法识别任意深度和名称下的秘密。
- [资料差分](scripts/check_profile.py)含 1,320 个命令和 162 个密码及一次性密码会话。另有 18 个 JSON 中网址密码的差异，vnpm 以 `***` 遮蔽。48 个独立检查覆盖隐私、缓存、响应、重定向和预演。原版可在公开缓存中保留资料、在变更其他字段时回传服务端给出的密码、输出密码及设置密钥，也会在预演时写入。vnpm 分别阻止这些行为。

### P10.12 终端二维码

- 为 `profile enable-2fa` 实现[低纠错级别字节编码](Vnpm/Data/Qr.lean)、[二维码矩阵](Vnpm/Data/QrMatrix.lean)和 [ANSI 输出](Vnpm/CLI/Qr.lean)。仿照 `qrcode-terminal` 逐个取 UTF-16 码元的低八位，超出单字节范围的字符不保证可逆。按版本 1 到 40 的容量选择、分块、交错纠错字和掩码。评分中的比例按矩阵面积放大后使用整数计算，尚未证明与 JS 浮点舍入在全部同分边界上等价。
- [11 条公开定理](Vnpm/Proofs/Qr.lean)证明长度、容量、选取第一个适用版本、超过 2,953 个码元时拒绝、余位和最小分数的同分决策等。未证明完整扫码解码性质。[单测](Tests/Qr.lean)逐版本检查每个可填位置被访问且仅访问一次。
- [228 组数据差分](scripts/check_qr.py)比较全部版本的边界、实际读取的码字、掩码和逐行矩阵，对小版本与最大版本还比较原始终端文本。四组含有未赋值的 JS 纠错数组元素，保留对原始数组及位置的独立断言。JS 取位时无符号右移得到零，Lean 使用零字节。

### P10.13 二次认证设置

- [启用和停用](Vnpm/Commands/ProfileAuth.lean)接受八种命令拼写。按已启用、未启用和待确认状态分流，重置成功后才继续设置。原账号使用 Basic 时先换取并保存令牌，本次会话沿用开始时的认证头。原版的组合 `_auth` 项会留在配置中，独立用户名和密码项会清除。迁移后操作取消或失败不撤回已创建的令牌，不声称可将远端变更和本地配置更新原子化。
- [13 条公开定理](Vnpm/Proofs/TwoFactor.lean)覆盖参数、状态、端点的账户一致性、迁移的凭据来源、扫码数据和恢复码校验、预演与离线无动作、重置顺序和确认请求。仅在设置响应中展示二维码和密钥，按用户请求在标准输出显示恢复码。支持管道输入输出，调用者需保护输出流。拒绝非 ASCII 的原始扫码地址，可使用百分号编码。未连接真实服务或验证手机扫码。
- [启停差分](scripts/check_two_factor.py)含 782 个命令与 540 个密码、令牌迁移、OTP 和网页验证会话。6 个空响应场景中，原版输出成功后再报错，vnpm 仅报告错误。另有 72 个独立检查，验证预演无请求、项目覆盖身份、两端点身份不一致、配置注入、空或重复密钥、无效二维码、恢复码、反射秘密、成功模式不符和重定向保护。

### P10.14 审计报告

- [审计数据](Vnpm/Audit/Report.lean)按包统计五级严重性，默认退出阈值为 `low`。依赖总数为清单节点数减一，分类计数含根节点，开发、可选和 peer 可以重叠。节点没有独立的 `peerOptional` 标志。按 npm 的英文排序后将整数形式的键移到前面。沿用现有的可打印 ASCII 排序模型。
- [报告输出](Vnpm/CLI/AuditReport.lean)支持详细、安装摘要、静默和 JSON，按名称共享访问集合避免循环重复展开。保留原版纯 `info` 报告的文本汇总异常，JSON 和静默模式可正常生成。此处只验证报告和退出码，尚不涉及网络或公告计算。
- [12 条定理](Vnpm/Proofs/AuditReport.lean)覆盖级别转换、排序排列、计数总和、阈值单调性和退出码。[544 组数据对照](scripts/check_audit_report.py)使用独立导出中的 Arborist 报告序列化和 `npm-audit-report`，对照七种阈值、四个报告模式、颜色、重叠标志、循环、间接项和不同修复提示。

### P10.15 批量审计请求

- [依赖清单](Vnpm/Audit/Bulk.lean)根据锁文件或 `--no-package-lock` 的理想树选取包。按工作区、忽略类型、链接、链接目标和版本过滤，按真实包名聚合去重。使用默认注册表的固定路径。显式 `audit` 在 `--dry-run` 和 `--no-audit` 下仍读取公告，离线或无可上报项时不发请求。**npm 离线时显示零条，表示没有获得公告，不能据此判断依赖没有问题。**
- [传输层](Vnpm/Runtime/AuditClient.lean)仅将清单字节交给无继承环境的 Node 内置 zlib 压缩，使用系统 gzip 验证解压还原。复用密封请求体和基于路径的凭据选择。对端点错误保留响应与诊断，屏蔽敏感头和反射的令牌。此阶段通过空报告及异常路径，非空公告的完整计算和 `fix`、`signatures` 分别跟进。
- [11 条定理](Vnpm/Proofs/AuditBulk.lean)覆盖分组索引、筛选、去重、上报项与合格节点的双向对应、链接目标排除、禁用和离线无动作、实际提交参数。[798 个命令差分](scripts/check_audit_bulk.py)含原始 gzip 请求体、别名、工作区、缺失锁、全局和错误模式。另有 36 个重定向、凭据与隐私差异，原版可转发清单到其他路径或展示 Cookie 和凭据回显。

### P10.16 公告判定和版本范围

- [公告](Vnpm/Audit/Advisory.lean)读取已发布版本及依赖约束，按普通、可选、peer 顺序查找依赖。捆绑依赖判断范围相交，其余检查是否有满足约束的未标记版本。找不到版本或约束无法解析时，原版保守标记。未声明该依赖时不标记。版本已下架时可以使用锁树边的约束。
- [分组](Vnpm/Audit/Survey.lean)复现原版按主次版本分组、首尾取样、跳过部分预发布和二分。若首尾同时命中，可能将中间本可使用的版本也标记。[范围汇总](Vnpm/Audit/Ranges.lean)只依据当前已知版本压缩。不能将取样或压缩结果视作对所有版本的精确判断。
- [15 条定理](Vnpm/Proofs/Advisory.lean)与[2 条取样边界定理](Vnpm/Audit/Survey.lean)覆盖排序、压缩长度、分组不丢版本、实际取样记忆、替代版本存在性、约束缓存的逐条正确性、直接与间接判定、包名不一致和输出字段。[1,236 组数据对照](scripts/check_advisory.py)比较公告序列化、增删版本、单项判定、范围、跨多层的推断和无效数据。另有 6 组缓存差异及 6 个新鲜数据对照。相同 ID 和范围的公告更新描述或严重性时原版可能沿用旧值，vnpm 以本次公告为准。

### P10.17 审计依赖图

- [图遍历](Vnpm/Audit/Analysis.lean)从实际锁树节点沿入边追索间接影响。按公告 ID 去重，相同范围保留不同原因，按新节点推进，最后建立双向关系、处理循环和传播建议。[修复选择](Vnpm/Audit/Remedy.lean)先找符合原约束的未命中版本，再尝试同一主版本和跨主版本，单独列出发布时间限制。保留标签等导致 `isSemVerMajor` 缺失的情况。这里只给建议。
- [读取和缓存](Vnpm/Runtime/AuditGraph.lean)通过常规元数据请求获取各版本声明。与 npm 一样，元数据获取失败按没有可选版本处理，仍检查锁树中的版本。公告的键根据包名与来源 ID 的 JSON 计算。内容按 UTF-8 摘要寻址，索引大小按 JavaScript 字符串的 UTF-16 单元计。缓存写入失败给出警告。计时、磁盘和摘要实现复用原信任边界。
- [17 条定理](Vnpm/Proofs/AuditGraph.lean)涵盖自动修复候选的充要条件、非注册表约束、窗口提示、原因筛选、严重性下界、直接关系、双向关联、节点判定、报告排列和查询范围。[828 个 CLI 差分与 108 步缓存交叉读取](scripts/check_audit_cli.py)包括分支、循环、别名、工作区、下架版本、标签和预发布。保留缓存原始索引，核实键、内容摘要、大小和时间区间后仅替换索引时间及其校验。另有 12 个独立保护检查，原版可以按服务器回复追加请求清单以外的包，vnpm 拒绝。

### P10.18 安装审计

- [启用条件和汇总](Vnpm/Install/QuickAudit.lean)根据项目、全局、配置来源和命令选择。预演不额外上报，普通安装按元数据汇总，不因公告改变退出状态。普通安装遇到审计端点错误时按原版省略审计结果，独立 `audit` 仍报错。离线时没有获取公告，沿用上游零计数，不能由此确认依赖安全。
- [安装通路](Vnpm/Runtime/InstallAudit.lean)按已解析、展开捆绑依赖的逻辑树审计，选定工作区时按入选的工作区过滤，按最终保留的包重算安装统计，兼容只更新锁、链接布局及脚本审核提示。为保持结果可重复，当前按顺序完成审计和解包。上游可并发，未承诺请求并发度相同。
- [12 条定理](Vnpm/Proofs/QuickAudit.lean)覆盖显式关闭、预演、默认全局、隐式工作区更新、不同退出条件、节点计数及 JSON 字段选择。[792 个命令差分](scripts/check_quick_audit.py)包括无清单目录、全局、配置来源、工作区、省略类型、审计级别、颜色、离线和端点故障。按现有 `checked_time` 规则核实并保留原始计时行。只替换通过检查的耗时。

### P10.19 审计修复

- [修复计划](Vnpm/Audit/Repair.lean)与[解析器](Vnpm/Resolver/Requests.lean)复用现有依赖图、公告范围、候选选择、用户脚本授权和安装事务。普通更新避开已知受影响版本。命令行显式 `--force` 才能按项目或工作区调整依赖声明，且必须对应原有依赖边、包名和元数据中的具体版本。没有可用更新的依赖可能保留，完成后按实际报告返回退出状态。发布时间窗口阻止修复时即使配置了 `--audit-level=none` 仍返回 1。
- [执行路径](Vnpm/Commands/Audit.lean)在安装前复查审计开始前取得的项目快照，提交前沿用安装事务的再次检查。冲突检测有时间窗口，无法提供跨文件原子比较和交换。预演只查一次公告，按上游行为将原报告中已被替换的节点显示为空路径。实际执行后以第二次审计为准，首次公告请求失败时也可能写入项目。离线零计数不表示已修复。
- [9 条新定理](Vnpm/Proofs/AuditRepair.lean)证明每个显式替换都能追溯到授权、已有依赖和对应的修复建议，验证未授权时不生成替换及窗口对退出码的影响。另复核了节点判定定理。[984 个命令差分](scripts/check_audit_fix.py)覆盖安装、依赖链、脚本授权、缓存、捆绑、工作区、锁、预演、端点与完整性错误。24 个独立保护检查包含项目配置强制升级、别名新增依赖、包名不符及审计期间修改清单或锁文件。原版可覆盖并发编辑，vnpm 在这些用例中保留改动并返回 `EAUDITSTALE`。

### P10.20 查询中的公告筛选

- [解析条件](Vnpm/Graph/Query/Parser.lean)支持按严重性和 CWE 筛选。`[severity]` 允许任意值，多个严重性取任一匹配，多个具体 CWE 取全部匹配，`[cwe]` 要求非空。逗号分隔的条件组取任一命中。先计算 SemVer 范围交集，再按服务器顺序保留完整公告。嵌套选择器继承已有回复，子查询新取的回复不写回父级。
- [请求与筛选](Vnpm/Graph/Query/Vulnerable.lean)按当前候选节点的安装名和版本去重，排除项目根、缺失节点和私有包，使用与 `audit` 相同的固定压缩端点。候选集为空时无请求，候选仅包含根节点时原版发送空对象，vnpm 同步。磁盘读取采用现有单工作线程下的同层登记顺序，带作用域的链接目标随其链接登记。虚拟树保留锁文件顺序。
- [11 条定理](Vnpm/Proofs/QueryVuln.lean)涵盖请求字段来源与完整性、私有包排除、全部 CWE 判定、公告和匹配条件溯源。[567 个查询及 60 个审计补全差分](scripts/check_query_vuln.py)含固定提交中的全部 7 条 `:vuln` 选择器，比较压缩请求体和次序。另有 24 个独立检查。原版可能在离线或 307 跳转后发送清单，vnpm 分别返回 `ENOTCACHED` 和 `EUNSAFEREDIRECT`。

### P10.21 签名审计的清单和报告

- [依赖选择](Vnpm/Audit/Signatures.lean)针对安装树的出边，按来源筛选工作区，保留别名所指的包名和作用域，先收集注册表再排除非注册表、缺少版本、工作区本身及省略类型。共享位置保留首条符合条件的边。[报告](Vnpm/CLI/SignatureReport.lean)区分注册表提供密钥但包缺少签名、签名无效及来源证明无效，按包名排序列出，支持纯文本、颜色和 JSON。无支持密钥且无已验证来源证明时返回错误。
- [14 条定理](Vnpm/Proofs/Signatures.lean)证明入选约束、位置唯一性、来源、失败与缺失分类、报告排序和退出状态。[1,584 组数据差分](scripts/check_signatures.py)包括 960 组选包条件和 624 组报告，后者给两边输入同样的验证结果和时间。此项仅核实选包、分类、输出和状态，未执行密码学验证。

### P10.22 注册表签名

- [身份和签名策略](Vnpm/Audit/RegistrySignature.lean)按已安装的确切版本读取元数据，核实包名、版本键、清单内版本和可选的 `_id`，只使用 `dist` 中的原始签名与完整性值。发布时间必须早于密钥到期时间，缺失发布时间沿用 2015-01-01 UTC。要求版本规范化结果与安装版本一致，携带签名或证明时必须有可用的完整性摘要。
- [验签适配器](Vnpm/Runtime/RegistrySignature.lean)用独立 Node 进程执行内置 `crypto.verify`。只向标准输入发送公钥、消息和签名，按原顺序处理多条结果。要求规范的 Base64 签名。此处核实的是注册表关于包名、版本与摘要的声明，并未重新计算本地安装目录的摘要。
- [13 条定理](Vnpm/Proofs/RegistrySignature.lean)覆盖身份、摘要、期限、授权来源、实际签名消息、所有签名必须取得成功结果、计数和结果解析。公钥解码与密码学原语属于信任边界。[240 组对照](scripts/check_registry_signature.py)使用测试进程内生成的临时 P-256 密钥和真实签名。原版只替换 `packument()` 数据来源，保留 `pacote.RegistryFetcher.manifest()` 选择、身份检查、过期处理和验签。与 vnpm 对比多签名、作用域、错误包名、变更摘要、SHA-1 兼容字段和过期边界，两边均禁用出站 TCP。

### P10.23 签名审计、TUF 和来源证明

- [命令实现](Vnpm/Runtime/AuditSignatures.lean)选用磁盘安装树，按目标注册表获取公钥，逐项查询版本元数据。当前串行处理，上游支持并发。只对注册表声明和来源证明验签，不检查安装目录内每个文件的内容。
- [可信源](Vnpm/Audit/Trust.lean)要求注册表来自项目外的受信配置，强制启用 TLS 校验，测试只允许数字回环地址使用 HTTP。按注册表主机和路径查找密钥，只有 TUF 明确报告缺少目标时才回退到注册表。不覆盖已验证的空列表。拒绝项目内缓存、链接和多硬链接文件。缓存根和既有信任状态仍需用户妥善保管，检查与访问之间存在并发改动窗口。
- [来源证明](Vnpm/Audit/Attestation.lean)要求恰好一个主体，绑定规范包名、版本、SHA-512 和声明类型。对引用密钥的声明检查透明日志时间与密钥期限，其他声明走证书验证。[SDK 接口](Vnpm/Runtime/Sigstore.lean)沿用 P9 的固定安装，依赖 Node、Sigstore 与 TUF 实现及其种子、时间与文件系统。[19 条定理](Vnpm/Proofs/SignatureTrust.lean)覆盖来源、目录、回退、目标对应、主体与密钥条件、失败传播及验签调用顺序，未形式化外部密码学和网络。
- [本地差分](scripts/check_audit_signatures.py)在隔离环境保留两侧真实验证逻辑。[临时签名仓库](scripts/signed_repository.py)仅重定向测试进程的 TUF 传输，使用一次性签名和固定提交中的有效包签名、证书与来源声明。648 个命令场景包括跨作用域、认证头分离、损坏的元数据及变更后的载荷。保留原始耗时输出并以实测时长约束秒数字段。80 步跨实现缓存测试覆盖复用、恢复损坏的目标、拒绝错误的时间戳签名和恢复。未访问真实在线信任服务。
- 36 个独立保护检查保留上游行为。原版离线仍请求 TUF、允许密钥重定向、把无摘要的签名列作缺失、接受空证明列表或与载荷不一致的声明类型、可通过符号链接写缓存。vnpm 分别拒绝，未计为匹配。

### P11.1 包的文档、问题与代码仓库

- [包网址选择](Vnpm/Package/Url.lean)与[仓库地址](Vnpm/Package/Repository.lean)覆盖主页、问题地址与邮件的优先级、GitHub、GitLab、Bitbucket、Gist、SourceHut 和其他主机的地址规则。仓库目录和分支分别处理，保留上游再次执行 encodeURI 的结果。非托管 URL 使用现有配置解析器，尚未实现整个 WHATWG URL 标准。
- [三个命令](Vnpm/Commands/PackageUrl.lean)按本地前缀解析，复用目录、注册表、Git 和归档读取。没有参数时才按工作区展开，其余情况依次处理传入的包。禁用浏览器时多个 JSON 结果合并，启动下一次浏览器前则先输出已缓冲的字段。配置命令保留原始值，普通命令在校验阶段按 nopt 的布尔类型处理 browser。外部程序以单个编码后地址作为参数，不交给 shell 求值。
- [15 条定理](Vnpm/Proofs/PackageUrl.lean)覆盖地址优先级、主机凭据与显示地址无关、仓库来源、工作区选择、浏览器开关、协议和参数。[差分](scripts/check_package_url.py)在 2,885 份清单上分别核对三种原版 getUrl 的结果及错误 pkgid。1,371 个命令场景及 54 个本地 Git 场景逐项核对执行结果，使用记录参数的替身浏览器，未调用真实桌面程序。另有 16 个独立检查。原版可把带密码或令牌的包地址传给浏览器或写入输出，JSON 可隐藏部分令牌。vnpm 检测到密码或令牌时返回 EUNSAFEURL。

### P11.2 全部命令的分派与覆盖表

- [分派实现](Vnpm/CLI/Dispatch.lean)用[六条定理](Vnpm/Proofs/Dispatch.lean)中的可达性结论消除两个缺失分支。所有解析成功的顶层命令都能找到描述，所有进入 `.run` 的路径都能取到[处理器](Vnpm/CLI/Handler.lean)。工作区、用法及选项报错仍保留原路径。处理器和 `view`、`cache add` 的包来源都用穷举匹配。
- [覆盖表](docs/COMMANDS.md)逐项关联 68 个顶层命令、11 个子命令、56 个别名、77 个上游命令测试文件和默认差分入口。[检查器](scripts/check_matrix.py)对照原版工作区及校验属性、191 个全局配置键和 555 处选项引用，在 135 个命令场景核对实际执行结果。SBOM 保存原始输出，单独约束生成时间与 UUID。另增 18 个本地清单 `view` 用例。未据此推断所有选项值、组合或原测均兼容。

### P11.3 配置值与解析诊断

- [配置差分](scripts/check_options.py)从固定提交提取命令及选项，核对每处帮助引用的连写、分写、别名及布尔取反，并测试所有全局配置键。3,446 组输入逐项比较值及类型、键顺序、位置参数、警告和错误。用 [Lean 探针](Tests/ArgvProbe.lean)调用实际扫描、校验与加载函数。两个动态路径的首次赋值会更新默认层，独立检查其结果。
- [校验](Vnpm/Config/Validation.lean)保留显式空数组对低优先级配置的覆盖，区分可空列表和默认空值，按字符串解析 `replace-registry-host`。用 libuv 接口枚举实际本机地址并按名称分组，传输层将选定地址传给 curl。[八条定理](Vnpm/Proofs/Validation.lean)覆盖列表值的来源与保留、缺少有效元素时的标记，以及校验时地址必须为空或出现在接口快照中。未证明系统枚举或操作系统的绑定结果。
- [配置读取](Vnpm/Commands/Config.lean)将支持的时刻按 UTC 毫秒序列化，单独读取 `before` 时由固定的 [Node 程序](Vnpm/Runtime/Node.lean)按本地时区输出，仅传入整数时间戳。新增 248 个命令对照及两个带本机地址的回环 ping。日期的旧式拼写、其他时区解析、数值与空白边界继续单列测试。

### P11.4 配置边界

- 共用 [ECMAScript 空白表](Vnpm/Data/Space.lean)，处理字符串后紧接 `--` 的隐式值和整数属性排序。[数值转换](Vnpm/Config/Numeric.lean)支持二、八、十六进制、带符号的小数、负无穷等。仍使用 Lean 的精确十进制存储，未覆盖超出 JS 安全整数范围时的全部浮点舍入。
- [日期转换](Vnpm/Config/Before.lean)区分带时区、无时区本地时钟、ISO 纯日期和旧式数字日期。无时区本地时钟查询系统 tzdata，选择切换前后的有效偏移。注册表时间沿用 ISO 解析，支持扩展年并限制到 JS 可表示的毫秒范围。尚未穷举旧式英文日期格式。
- [十条定理](Vnpm/Proofs/Options.lean)覆盖时区无关性、固定偏移、单次跳时或重复与普通时段、日期字段范围、进制累积及参数分隔符。时区证明针对给定偏移函数，假定四日窗口内至多一次切换且偏移在一天内，系统时区数据库的正确性独立于这些定理。
- [命令行值检查](scripts/check_options.py)保留 P11.3 的全部输入，扩到 7,331 组，另有默认环境及五个指定时区的 330 组日期。包括 2024 年纽约、伦敦的切换、闰日、月末和公元零年。

### P11.5 上游基线

- [验证入口](scripts/upstream.py)用[仅回环的临时网络](scripts/loopback.sh)覆盖全部 16 个上游工作区，另做模板检查。根 129 个文件、15 个工作区共 104 个文件以及 17 组 lint、postlint 通过。Arborist 需要[本地注册表夹具](scripts/upstream_registry.py)。文档构建后的 29 个搜索与查看器场景在两侧匹配。
- 第 16 个工作区 smoke-tests 的七个文件通过五个，原版两个联网文件中三项安装在断网时失败。保留原断言和退出状态，详见[复现与限制](docs/UPSTREAM.md#p11-隔离回归)。这些上游 TAP 结果不计入 vnpm 的命令通过数。

### P11.6 入口与全局布局

- [Node、Bash、cmd、PowerShell 和 node-gyp 入口](bin) 与 [Node 模块](index.js)只负责定位和调用。开发树先执行 `lake build`，可以直接 `node .`、`bin/npm`、`bin/npx`。安装时公开 `vnpm` 和 `vnpx` 两个名称，不替换系统命令。前缀和 shim 工具在可用时调用 execve，否则同步转发退出状态。标准命令的 Node 入口在 P11.9d 起监督原生子进程。导入顶层 JS 模块按上游抛出 API 移除错误。
- [选择器](Vnpm/CLI/Launcher.lean)与[七条定理](Vnpm/Proofs/Launcher.lean)限制全局候选与生命周期入口。项目指定的 prefix、userconfig、globalconfig 不得更换可执行文件。只允许受信前缀下的 vnpm，拒绝重定向到别处的子目录、链接文件和不匹配的引导代码。[文件检查](Vnpm/Runtime/Launcher.lean)假定安装目录和用户选择的前缀受信且检查后未被替换。孤立的原生文件不提供可被 Node 加载的 npm_execpath。
- [启动器测试](scripts/check_launchers.py)覆盖 244 个模块和 CLI 用例、48 个前缀选择、2 个缺失二进制错误、node-gyp 两条路径及三组脚本内容对称性，另有 60 个语言环境帮助用例。修复了 `ls -h` 等根据启动时的 Unicode 默认值切换选项拼写的问题。Bash 在 Linux 验证了相对链接、同目录 node、node.exe 及 PATH 三种布局。cmd 与 PowerShell 仍待实际平台验证。

### P11.7 精简运行时

- Lean 4.37.1 在传递导入 `Lean` 模块时生成调用 `lean_initialize` 的 C 代码。生产路径使用 [Std 的 Parsec 与有序 JSON](Vnpm/Data/Json.lean)、[字符串转义](Vnpm/Data/Escape.lean)和[十进制数](Vnpm/Data/Decimal.lean)后只需要 `lean_initialize_runtime_module`。原生 vnpm、vnpx、vnpm-prefix 在本机 x86-64 合计从约 414 MiB 降至 44.4 MiB，测试程序仍直接导入 Lean 的 JSON 模块用于对照。
- [十条定理](Vnpm/Proofs/Scalars.lean)验证比较与十进制交叉相乘等价，毫秒偏移取整、指数移动与范围上限，以及 UTF-16 代理对的合法性、标量范围与唯一性。负指数很大时无需为比较、显示或取整构造对应的 10 的幂。
- [7,754 个 JSON 输入](scripts/check_data.py)对照 Node，覆盖可表示的 BMP 字符、全部高代理区间各三个样本、错误转义和科学计数法。[Lean 单测](Tests/Json.lean)另与原解析器比较 132 个数字和 361 个转义组合。孤立 UTF-16 代理项仍替换成 U+FFFD。保留十进制精度，未模拟 IEEE 754 双精度的溢出、下溢和全部舍入行为。

### P11.8a 重装内置依赖

- 用完整 vnpm 包自更新时，原版会在移开旧目录、解开新包后判断子包的 bin 是否存在。vnpm 延迟交换目录，原先读到了旧链接，导致变更报告漏项，且 `--no-rebuild-bundle` 会漏建链接。
- [安装观察](Vnpm/Runtime/BundlePlan.lean)按包位置只读新解包目录。[构建队列](Vnpm/Install/BundlePayload.lean)加入已变更的内置子包，仍排除独立下载和替换。[新增定理](Vnpm/Proofs/BundlePayload.lean)证明其他包路径保持不变、映射受限于选定目录的安全后缀，且增加的构建项都来自未忽略的内置变更。
- [54 个新增步骤](scripts/check_install_bundles.py)对照 npm，交叉检查本地和全局安装、重装、删除、直接和嵌套的内置依赖、归档中已有文件及两个关闭选项。

### P11.8b Linux 离线分发

- 运行 `python3 scripts/package_release.py` 在 `.lake/dist/<sha256>/` 生成私有 tgz。支持本机 Linux/glibc 构建，已测 x86-64。包只注册 vnpm、vnpx，保留兼容启动器。需要本机 Node、GNU strip 及上游文档开发依赖。构建和回归都在独立的仅回环网络下运行。
- [分发脚本](scripts/package_release.py)从指定提交复制 node-gyp 13.0.0 的 20 个包、Sigstore 5.0.0 的 49 个包以及 node-gyp 两个转发脚本。两个依赖树分别核对固定摘要。265 个文档文件由单独副本产生。三个原生文件仅在暂存目录剥离符号。清单记录相对路径、模式与 SHA-256，用于复核内容，不构成发行人签名。
- [打包检查](scripts/check_release.py)两次独立暂存并生成字节相同的 gzip 包，验证 1,239 个载荷文件，再用两套工具对照本地和全局安装、自重装、ci 与卸载共六对操作。132 次安装后命令检查包括移动整个安装目录、帮助搜索、子进程、node-gyp 与脚本入口。原始输出、缓存行和时间范围保留在 `.lake/build/release-raw/`。
- 原版卸载在多工作线程下按文件读取完成顺序枚举子包。一次复验中，默认环境 64 次预演出现 30 种顺序，12 次实际删除有 8 种顺序。沿用现有可写安装测试的 `UV_THREADPOOL_SIZE=1`，双方都设置，复验 64 次和 12 次均只有一种顺序。未排序或过滤原始输出。

### P11.9a 在 vnpm 上运行原始冒烟测试

- 分别运行 `python3 scripts/smoke.py development` 与 `python3 scripts/smoke.py packed`。在独立网络、临时目录和前缀中使用 npm 包名和命令名，外层工作区命令及子进程均走 vnpm。保留七个原测文件、开发依赖和原快照，执行前后比对输入。仅临时测试包可发布到回环代理内的 mock。测试布局中的 docs 工作区在 prepack 时检查已独立构建的分发文件摘要。
- 打包模式按上游 `scripts/smoke-tests.sh` 的顺序，让 vnpm 自己执行版本变更、pack 和安装。使用上游的完整 40 位 Git 提交号标识兼容版本（vnpm 本库是 64 位）。直接使用独立 Python 分发包会和模拟发布所用的 tarball 摘要不同，首次试跑因此取包失败；改用同一 pack 流程后两种布局的模拟发布和全局自替换都通过。
- [入口](Vnpm/Runtime/Launcher.lean)只从已核对引导文件的安装目录中读取常规清单文件，原包名加规范 SemVer 可选用安装版本，其余保留兼容基线。[选择器](Vnpm/Proofs/Launcher.lean)与[版本报告](Vnpm/Proofs/Version.lean)新增四条定理，约束版本来源、配置优先级及同名项目。新增 27 个版本相关进程用例。
- 初次两套 TAP 都通过 3 个文件。保留断网的 large-install 与 proxy、缺日志的 index 以及 npm-replace-global 的 JS 延迟加载注入失败。该注入要写入 JS 版的 `lib/cli/exit-handler.js`，原生执行路径目前没有这个模块。

### P11.9b 诊断参数

- [参数扫描器](Vnpm/CLI/Argv.lean)在同一次转换中记录 nopt 的展开形式和已识别选项，兼容简写、等号、多重否定、带短横线的选项值与分隔符。[两条定理](Vnpm/Proofs/Argv.lean)分别验证任意输入的状态投影（含错误）和停止解析后的逐字后缀。
- 在原有 871 个基础用例与 7,331 个类型检查用例中额外逐一比较成功解析后的 `parsedArgv.cooked`，错误仍按原文比较。未脱敏参数只在进程内传递，不能直接写入诊断流。

### P11.9c 日志与计时

- [终端和文件事件](Vnpm/CLI/Trace.lean)及[运行时](Vnpm/Runtime/Trace.lean)覆盖启动、配置层路径、展开参数、版本、结束状态、错误日志路径、清理及 `--timing`。命令错误与脚本共用退出提示。记录实际单调时钟边界，不合成 JS 堆大小、栈帧或 Arborist 计时器。命令内部的详细事件和超长日志的分卷仍待补齐。
- [13 条定理](Vnpm/Proofs/Trace.lean)约束参数两种表示和计时文件的隐藏条件、静默输出、时间差、候选删除范围、保留数量以及项目配置隔离。涉密命令和敏感选项两种表示同时隐藏。没有证明任意用户文本都不含凭据。只记录结构化错误码和用法，不复制子进程输出或环境变量。
- 文件只能独占新建。同毫秒并发首次实测 32 个进程每轮有 5 至 9 个没有日志，改为冲突后等到下一毫秒再试，六轮各 32 份。只清理严格命名、单硬链接的常规文件，跳过符号链接目录、项目可影响清理的配置以及相似名字的文件。假设目录在检查和操作间不会被替换，由操作系统提供权限和原子新建语义。
- [差分](scripts/check_trace.py)比较 108 组含全树的 CLI 行为，另验 5 组原始异步退出、4 组 ci 失败、10 组隔离与脱敏、32 个并发进程。计时只替换校验过的运行标识和毫秒数，原始流和文件保存在 `.lake/build/trace-raw/`。ci 另核对原版 97 行错误正文的完整摘要、路径行和日志内错误记录。堆信息与调用栈差异单列。
- 两种布局重新运行上游冒烟后 `test/index.js` 均通过，合计各通过 4/7 个文件。模拟发布、替换和更新仍通过。保留两个断网文件、一个写入 JS 实现文件的延迟加载子测失败及上游原有 TODO。

### P11.9d 全局自替换的退出路径

- [命令入口](bin/launcher.cjs)在启动原生进程前加载[退出处理器](lib/cli/exit-handler.js)，继承标准流，定向转发信号，清理监听器并传播退出码或信号。此路径多一个 Node 进程，直接调用原生文件不经过它。遵循调用方同步等待这个进程的约定。SIGKILL 无法由父进程转发。
- 生命周期选择 `npm_execpath` 时连同处理器检查已安装内容。[新增定理](Vnpm/Proofs/Launcher.lean)约束选择所需的两个检查结果。271 个模块和 CLI 用例复验，增加六组定向信号、三种移走运行中安装目录后的退出、四种处理器完整或被修改的脚本入口场景。安装清单增加一个 JS 文件。
- 完整运行两个冒烟布局。原版 `test/npm-replace-global.js` 的三个子测均通过，包括第三个测试主动改写临时安装内的退出处理器，观察延迟加载失败和新命令已经生效。此前的 4/7 变为两套各 5/7，与断网原版相同。仍保留 large-install 和 proxy 共三个联网失败。

### P11.9e 代理与大安装的隔离验证

- 分别运行 `python3 scripts/smoke.py --fixture-registry original`、`development` 和 `packed`，详见[测试地图](docs/UPSTREAM.md#p11-冒烟的回环注册表)。三套 TAP 各通过 6/7 个文件，均通过原始 proxy 和 npm-replace-global。测试进程仍然报错退出。原始断网模式保持可用。
- [测试注册表](scripts/smoke_registry.py)只提供经过核对的上游 abbrev@1.0.4 数据。上游 proxy 设置 HTTP_PROXY 并断言安装后的 package.json，不能据此声称 HTTPS 一定经过该 HTTP 代理。CONNECT 与代理选择另有 P5 回归。
- 唯一失败文件 `large-install.js` 中两个分支都需生产注册表。锁定的 1,306 条记录包含 1,178 个不同 URL，Arborist 样本里只有 109 个摘要匹配。缺失内容返回真实 404，不生成替代包，不缩小依赖树，不运行第三方安装脚本。

### P11.9f 全局更新 npm 保留内置配置

- [写入决策](Vnpm/Install/Builtin.lean)与[收尾步骤](Vnpm/Runtime/Builtin.lean)对应 `lib/utils/reify-finish.js`。仅使用原安装内置文件的未展开内容，按 INI 重新编码并保留末尾换行。未加载、未选择该安装槽、卸载后缺失、本地安装和不应输出报告的中间安装不写入。
- 已安装时 `install -g --dry-run` 仍可能修改现有 npmrc，预演中目标目录不存在可能返回 ENOENT。链接目标只允许本次参数明确指向的实际目录。符号链接文件、硬链接文件、目录及重定向到意料外路径的旧安装槽会被拒绝，避免覆盖无关数据。假设执行期间路径不被并发更换。错误发生在安装提交后，与上游一样不回滚已经完成的安装。
- [8 条定理](Vnpm/Proofs/Builtin.lean)约束来源、选择范围和允许的目标。对应 `test/lib/utils/reify-finish.js` 的[157 组双实现检查与 11 组独立文件保护断言](scripts/check_builtin.py)包括项目导出、已有配置、预演、目录和归档、空内容、注释、变量、数组与无关包。

### P11.12a 工作区对外入口与独立参数解析

- [导出表](docs/WORKSPACES.md)列出全部 12 个 main 和 260 项成员描述，含静态成员、原型、访问器和嵌套的流接口。使用[检查器](scripts/check_workspace_api.py)在固定导出中读取，校验链接目标与默认差分入口。计数按各导出分别计算，例如 Link 继承的 Node 能力也单独列出。尚未覆盖完整 JS API。
- [选项库](Vnpm/Arborist/Options.lean)复用 CLI 的逐词扫描器，单独启用 nopt 默认的无歧义缩写。分离 bin 与 arb 选项，按先命令后路径的顺序取位置参数。标量在收集完成后校验，保留首次出现的位置，最后一次的非法值不能恢复旧值。加入 V8 对赋值形式日期的本地日期处理，不声称支持全部英文自然语言日期。
- [七条定理](Vnpm/Proofs/ArboristOptions.lean)覆盖位置参数、诊断字段隔离、更新选项优先级和重复值追加。通过[4,423 组原版选项对象](scripts/check_arborist.py)逐字段、顺序和类型比较，包含 3,072 组固定种子的组合。另复查主 CLI 871 组、7,331 组配置和六个时区共 384 组日期。

### P11.12b Arborist 实际树与虚拟树

- 用 `lake build vnpm-arborist` 构建独立的开发工具。运行 `.lake/build/bin/vnpm-arborist actual . --loglevel=info` 查看实际树，`virtual` 读取锁文件。保留上游工作区帮助文本和版本 10.0.5，许可见 [ISC](resources/arborist-LICENSE)。`--quiet` 保留读取数量和耗时，`--loglevel=silent` 关闭终端输出。全局实际树的根目录和指回根目录的链接不加载项目清单。
- [展示](Vnpm/Arborist/Printable.lean)使用实际依赖图，按名称和位置分别排序。展开包、边、链接、覆盖、工作区和捆绑关系时共享访问集，重复引用只显示位置。嵌套超过 512 层显式报错。缺少普通锁时，`virtual` 保留 ENOLOCK。默认只读，`--save`、`--save-hidden` 和 `--logfile` 会触发[写入](Vnpm/Runtime/TreeSave.lean)。保存重用隐藏锁时不会切回项目锁。没有 node_modules 时不创建隐藏锁。保存可能同时更新已启用的非空 Yarn 索引。拒绝非规范项目根、目录链接、符号链接和多硬链接文件。仍假设单写者，多文件保存没有崩溃恢复。
- [独立入口差分](scripts/check_arborist_cli.py)保留命令行、退出码、字节流、PID、时钟和目录内容到 `.lake/build/arborist-raw/`。对 382 组核验进程号、单调时钟上下限、毫秒与秒一致性后比较其余字节、文件和模式。另 72 组用独立 Node 进程取堆上限并验证上游专有日志、追加模式与日期文件名。17 组分别验证错误，12 组验证写入保护。没有在 Lean 中模拟 V8 堆、JS 调用栈及全局树访问未定义元数据的异常。尚未穷尽多计时器、坏链接、损坏锁和并发场景。
- [12 条定理](Vnpm/Proofs/Arborist.lean)涉及日志阈值、选项类型、访问集、锁文件目标和隐藏投影。其余命令按 P11.12c 推进。

### P11.12c.1 资助与许可证

- [只读索引](Vnpm/Graph/Inventory.lean)由实际图或锁文件图构建，在位置之外支持 name、license、funding、realpath 和 packageName 五个字段。按插入顺序查询，缺失值与 null、字符串分别处理。兼容 licence、licenses 和 licences，数组取首项，对象按对应的 type 或 url 索引。尚未仿真 JS Map 的对象身份、删除及重新插入后的可变索引。
- [查询](Vnpm/Arborist/Query.lean)和[读取](Vnpm/Runtime/TreeQuery.lean)先尝试原始版本至少为 2 的锁，失败或旧版时回退到磁盘。保留原来的日志级别、空行、计时、许可证计数及按数量和英语顺序排序的行为。资助查询按安装名匹配，信息写入 info 日志。区域排序沿用现有 ASCII 权重，未验证完整 ICU。
- **上游位置参数缺陷**。原版把余下参数留在 bin._，两个命令读取的却是 arb._，普通位置参数调用会在 shift 处抛出 TypeError。vnpm 接受帮助文本中的 `license . MIT` 和 `funding . foo`。原版和 vnpm 都可用重复的 `--_=MIT --_=tail` 产生数组到达真实查询实现。保留 20 组未经改写的崩溃记录，另与原版数组用法交叉验证，单独记为兼容差异。
- [对应 inventory.js 和两个命令的差分](scripts/check_arborist_query.py)包含 836 组索引、456 组 CLI 直接匹配和 84 组无锁回退时 JS 栈与 Lean 错误的分别断言。涉及磁盘回调顺序时双方用一个 libuv 工作线程。[11 条定理](Vnpm/Proofs/ArboristQuery.lean)约束索引查询与顺序筛选的等价、许可证优先级和计数、未声明许可证和资助筛选。

### P11.12c.2a 工作区与外部文件依赖

- 原版 `build-ideal-tree.js` 让多个选中工作区共享添加列表，最后写入的同名相对路径可能在另一个目录指向不同位置。同时选中根和 `pkgs/b`，添加 `../p` 时，原版可能把子包的 `file:../../../p` 写到根项目，访问原目标以外的路径。两个请求各自的输出必须重新指回同一外部目录。vnpm [保留各自的相对路径](Vnpm/Resolver/Requests.lean)，没有外部路径时仍复用共享列表，以保持项目内工作区行为。
- [13 条路径定理](Vnpm/Proofs/Relative.lean)覆盖切分、归一化、共同前缀消除和往返。[5 条请求定理](Vnpm/Proofs/Requests.lean)连接 `fromFile`、`resolvedSpec`、外部目标判断与请求列表选择。`external_preserved` 证明给请求者解析出的外部文件依赖在其自有列表中时，整组依赖沿用自有的拼写。结论只涉及 POSIX 词法路径。符号链接、硬链接、权限和并发替换依赖运行时检查。
- [4,476 组对照](scripts/check_paths.py)使用 Node 内置 `path.posix`，逐项核对目标、相对拼写、二次解析与目录边界，覆盖多层回退、相邻前缀、Unicode、空串和重复分隔符。另在 [Lean 回归](Tests/Paths.lean)中检查根项目、嵌套工作区和相似目录名。

### P11.12c.2b 独立理想树命令

- [选项与请求](Vnpm/Arborist/Plan.lean)支持同时增删、升级、工作区过滤、锁文件、安装策略、依赖分类与打包。沿用同一个[求解器和验证入口](Vnpm/Runtime/TreeResolve.lean)，使用独立的目录、缓存和 HTTP 头，不加载 npm 的用户配置层。仅在显式请求保存时写项目锁和适用的 Yarn 锁。`--save --dry-run` 仍然保存，`--save-hidden` 独立出现时不写入。全局树无可保存的项目元数据，明确报错。
- [11 条定理](Vnpm/Proofs/ArboristPlan.lean)核对配置层隔离、转交字段的来源、四类列表的值与顺序、非法保存类型、显式关闭开关、图选项、缓存目录和重建后锁选项。已验证的边仍受 [Ideal.Result.resolved](Vnpm/Proofs/Ideal.lean) 约束。
- [843 组直接差分](scripts/check_arborist_ideal.py)含 175 组回环注册表、完整请求头、缓存、已有锁、别名、作用域、传递与可选依赖。另对 12 组全局保存核对完整 JS 调用栈及 Lean 错误，退出码均为 1。4 组根与子包共同添加外部目录时，原版产生 9 个节点，vnpm 产生 7 个节点。分别用预先写入两份依赖声明的原版求解结果核对完整打印树和锁文件。使用额外的空父目录隔离上游多退回的两层。事件计时、失败日志在下一步核对。

### P11.12c.2c 求解队列与事件

- [求解器事件](Vnpm/Resolver/Progress.lean)覆盖树初始化、实际树读取器创建、旧锁补充、请求、逐节点处理和最终标志校验。默认观察器静默。独立命令使用单调时钟，最终的 `fixDepFlags` 计时同时包含 vnpm 的包和边验证。显示时长不应理解为两端使用了相同的内部实现。
- 跟踪计时发现 16 组工作区执行顺序不同。与上游 `#applyUserRequestsToNode` 一致，所有实际选中的工作区均进入初始队列，含没有增删以及仅移除依赖的情形。若根项目没有工作区，则只输出一次过滤器警告。验证期间未对事件排序。
- [388 组直接差分和 2 组独立树对照](scripts/check_arborist_events.py)校验原始进程 PID、重复构造、同名计时次序、秒值的纳秒精度、子步骤累计时间上界和最终汇总。保留 stdout、stderr 与文件。另重跑 843 组理想树直接比较与 16 组分别断言。[7 条定理](Vnpm/Proofs/ArboristTimers.lean)核对初始节点集合、计时器冲突、未启动、时间倒退、结束与嵌套后恢复。

### P11.12c.2d.1 JSON 错误位置

- 从 `ideal` 解析非法清单发现截断一对代理项时的差异。[错误片段](Vnpm/Data/JsonContext.lean)以 UTF-16 单元计，显示完整字符对，原始错误写到 UTF-8 输出时用 U+FFFD 表示孤立单元，增强错误的 JSON 引用中则保留转义。V8 和增强解析器分别使用 10 与 20 单元半径。只有解析已失败才调用诊断函数。
- [2,980 个新增输入](scripts/check_error_context.py)对比上游导出的 `json-parse-even-better-errors` 的位置、底层 SyntaxError 与增强消息的 UTF-8 文本，包含 BOM、CRLF、截断、补充平面和控制字符。原有 102 组 JSON 错误差分继续执行。[7 条定理](Vnpm/Proofs/JsonContext.lean)覆盖窗口长度与上限、来源索引、配对、孤立项和错误恢复时下一单元的保留。

### P11.12c.2d.2 失败请求与诊断

- 依赖获取失败时[候选节点](Vnpm/Resolver/Candidate.lean)保留请求者位置，经放置和提升后仍可区分工作区、根和未从依赖边发起的请求。直接按标签查元数据失败时没有 `requiredBy`，根依赖则显示 `.`。区分缺失项目目录的 lstat 和缺失清单的 open。JSON 解析失败同时记录位置及原始语法消息。
- [124 组失败对照](scripts/check_arborist_errors.py)使用独立临时项目与空网络许可，核对失败时已结束和悬挂的计时器、输出两次的诊断、字段、静默模式、退出码与文件。原版 JS 帧按完整调用顺序检查，校验脚本的行列范围，保留原始流。Lean 不冒充 JS 调用栈，构造失败时也不会输出 Node 源码片段。
- [9 条定理](Vnpm/Proofs/ArboristErrors.lean)核对请求者、失败后的节点、迁移与放置、错误渲染的字段来源和文件路径。文件名可以包含单引号。文件诊断只解读已知的清单读取消息前缀与结尾，不据此操作文件系统。

### P11.12c.2e 请求、缓存与依赖放置日志

- [请求观察器](Vnpm/Registry/FetchLog.lean)使用本地缓存决策、单调时钟和实际尝试次数。忽略服务端自称的命中和重试头。请求 URL 和公告沿用凭据掩码，响应正文不进入传输日志。控制台和文件按自身级别记录。普通 npm 命令未订阅时保持既有输出。
- 用[真实放置结果](Vnpm/Resolver/Ideal.lean)记录选择、版本、依赖来源和约束。清单读取和内存文档缓存有独立事件。内存缓存目前是会话内的映射，未复刻 V8 的堆预算、LRU 淘汰和大文档限制，也不报告不存在的堆统计。
- [649 组命令、15 组重试、36 组缓存读取](scripts/check_arborist_log.py)使用本地回环服务、原版 Arborist 和 Lean 独立命令。对照每个请求、退出、文件、缓存及日志次序。两种实现各自写入初始缓存，再分别从相同字节执行命中、过期、更新和 304 重验证。仅替换已验证的 PID、耗时和缓存时间戳，额外用同环境的 Node 测量上游单独打印的 V8 堆上限。保留原始记录。
- [9 条定理](Vnpm/Proofs/FetchLog.lean)覆盖缓存命中、存储分支、绕过缓存、公告来源、正文独立性、结尾传输记录和放置字段与真实决策的联系。状态选择的证明不涉及网络、时钟真实性或整段日志的机密性。

### P11.12c.3a 独立命令的布尔开关

- 独立命令的 nopt 不声明所有参数的类型。非空文本 `--dry-run=0` 仍使原版进入预演，`--ignore-scripts=1` 会忽略脚本。将未声明的字符串直接交给严格读取布尔值的 npm 配置会丢失两项保护。[构造配置](Vnpm/Arborist/Plan.lean)时先固定执行所用的开关，原始参数日志不变。
- [630 组额外对照](scripts/check_arborist.py)调用原版构造函数，核对 13 个开关的缺省值、重复输入、连字符和驼峰拼写、空串、布尔值和非空文本。独立命令的 `dangerouslyAllowAllScripts` 仅接受解析后明确的布尔真值，原版还接受任意非空文本。这一项保留为安全差异，在 [Lean 测试](Tests/Arborist.lean)中验证。
- [5 条定理](Vnpm/Proofs/ArboristSwitches.lean)从执行器读取的配置反推预演、仅更新锁、忽略脚本、离线及脚本放行的来源。

### P11.12c.3b 本地安装、预演与清理

- [独立入口](Vnpm/Runtime/TreeReify.lean)复用安装执行器和真实变更计划，只在发现变更时使用依赖变化钩子。npm 外层的安装前后钩子和汇总在这个入口不运行。主动 prune 对没有锁、没有新请求的项目也会清理多余节点。保留原有依赖标志，工作区合并后移除失去所有入站链接的非根顶层节点。
- 上游 reify 同时加载实际树和理想树，在工作区中添加本地成员时，目标可以在参数解析前就已发现。将请求相对于各自工作区重写；外部目录始终保留每个请求的目标。独立 ideal 和 reify 的工作区添加另在单工作线程下分别重复 240 和 320 次。
- [预演](Vnpm/Arborist/Preview.lean)直接读取访问过的变更，保留次序与类型。`--dry-run --save` 仍会保存隐藏锁，linked 物理树则保存项目锁。保存前检查目录、路径与先前读到的文件。`--dry-run --package-lock-only` 没有生成差异，上游在打印树后报 TypeError，vnpm 保留同一错误并省去 JS 帧。
- [1,094 组直接差分](scripts/check_arborist_reify.py)覆盖清理、更新、增删、锁定、工作区、文件归档、链接、开关与受控脚本，另分别断言 64 组缺少差异的失败和 16 组路径保护。脚本仅用测试目录中的标记文件。共享求解器另复核 286 组写入、253 组预演、295 组回环安装和 242 组运行时求解。[13 条定理](Vnpm/Proofs/ArboristReify.lean)核对实际开关、保存目的地、预演变更、清理条件、请求与链接保留。

### P11.12c.3c.1 批量安装与缓存

- [下载队列](Vnpm/Runtime/Unpack.lean)沿用安装计划的访问次序。独立 Arborist 先校验来源、建立缓存请求，再检查各自内容地址。原版 pacote 的 `cache hit` 只表示创建了流，未找到文件时仍会请求归档。逐项消费时重新检查路径，验证字节与声明，不在内存中同时保留整批归档。常规 npm 命令仍逐个请求。
- [700 组冷启动安装、48 组预置内容](scripts/check_arborist_registry.py)比较退出、双流、完整文件和请求。包含锁、别名、作用域、可选与同级依赖、定制缓存、linked、四种摘要、离线和强制在线。预置内容另逐次检查目标清单与请求数。检查时只使用临时回环注册表。
- 开发中 350 组初次出现 91 组日志顺序差异。分批后，原版有一组先收到 p 再收到 q 的下载结果，请求到达顺序仍为 r、q、p。测试用双方 `--max-sockets=1` 比较完整传输日志，并按原连接设置另比较全部静默级别命令。多包子集在单连接下另跑 108 组各 10 遍。没有改写请求、重排日志或删去原有测试。
- [6 条定理](Vnpm/Proofs/Unpack.lean)核对缓存流的前提、最强摘要对应的内容路径、未命中后保留的请求属性以及最终授权。文件系统与摘要实现仍属信任边界。

### P11.12c.3c.2 损坏内容的清理和拒绝

- [下载](Vnpm/Runtime/Tarball.lean)在记录 HTTP 200 成功之前校验归档。独立 Arborist 在定义明确的单一内容地址上[复查本地候选](Vnpm/Runtime/CacheRepair.lean)，仅在完整性仍不匹配、规范路径一致、普通文件且单链接时删除。涉及多个摘要的内容地址不自动清理。沿用缓存路径检查到删除间目录项稳定的假设。
- 失败时保留归档来源、重试、实际与期望的算法和摘要。[输出](Vnpm/Arborist/IntegrityError.lean)区分日志的深度和终端异常的默认深度。未完成的解包及节点计时器从实际任务记录。
- [256 组损坏内容对照](scripts/check_arborist_integrity.py)覆盖四种算法、两种命令、离线、在线、终端颜色与静默，核验 JS 的两份完整帧和其余逐字输出、文件、请求。额外 8 组路径拒绝要求文件树原样保留。[7 条定理](Vnpm/Proofs/CacheRepair.lean)检查规范内容地址、唯一算法、清理条件和有效副本保留等性质。
- 另 32 组 `--prefer-online` 预置了正确的内容，但服务器两次返回错误字节。原版连正确缓存一起删除，vnpm 重新测量后保留了原文件。独立断言该差异，双方均拒绝安装。这里不把该差异计为兼容通过。

### P11.12c.3d.1a 独立安装脚本策略

- [构造选项](Vnpm/Arborist/Plan.lean)中的 `strictAllowScripts` 使用原版真值规则。独立 Arborist 不自动读取项目级 allowScripts 授权，字符串形式 `--allow-scripts=p` 也不是 JS 策略对象。未审查的外部依赖默认不运行，在严格模式下拒绝整次安装。工作区、忽略脚本、预演和显式绕过分别核对。
- [脚本构建器](Vnpm/Runtime/BuildScripts.lean)在依赖脚本启动前先检查链接和普通依赖。原样传递拒绝的来源、受影响事件和策略键。事务仍在失败时恢复原始状态。
- [360 组拒绝、44 组成功对照](scripts/check_arborist_policy.py)核对原版调用栈、输出、悬挂计时器和完整文件树，拒绝时检查依赖脚本及项目钩子均未留下标记。另有 144 组原本没有 `node_modules`，原版链接失败后会留下空目录，vnpm 撤销该目录。已有空目录的对照保留原目录。
- [5 条定理](Vnpm/Proofs/ArboristPolicy.lean)覆盖严格选项、是否审查、没有隐式授权、普通依赖进入脚本批次的必要条件及检查报告与未审查条目的对应。审批检查不涵盖进程自身的副作用。

### P11.12c.3d.1b 安装脚本和调用环境

- [脚本调用者](Vnpm/Runtime/Script.lean)区分 npm 配置导出和直接运行。独立命令继承调用环境，在子进程上写入事件、脚本、包字段和搜索路径。前台通知与标准流分开，后台留存真实终止状态和失败输出。由[构建器](Vnpm/Runtime/BuildScripts.lean)报告开始、完成和子任务计时，等待本轮子进程退出后再处理下一阶段。
- 原版的 linked 根代理具有 isRoot，isProjectRoot 为假，location 未设置。显式绕过且未忽略脚本时，代理即使没有新增依赖也参加 preinstall、install、postinstall。外层 npm 自己的根脚本仍按原有规则执行，已补充[105 组 npm 对照](scripts/check_linked_scripts.py)。存储包的日志和计时器使用实际安装位置，授权和可选失败传播仍使用逻辑身份。预览中未设置 resolved 的链接按原版显示 undefined。
- [独立脚本对照](scripts/check_arborist_hooks.py)有 634 组本地、96 组模拟注册表及 24 组并行任务。并行任务须按顺序启动，每阶段仅有项目和依赖两条成功完成记录可互换，记录中的事件、包、退出码和信号均独立检查。另有相同条件下的前台串行对照，保留两侧原始流。
- 另 48 组传入 `0`、`no`、`unexpected` 和 `null`，逐一在相同路径以原版显式布尔值作控制。30 组中原版非空字符串也授权运行，vnpm 只接受明确的布尔真值，单列安全差异。[11 条定理](Vnpm/Proofs/TreeScripts.lean)核对根代理准入、环境覆盖、物理位置、捕获结果及退出码和信号。进程调度和脚本自身的行为仍在信任边界外。

### P11.12c.3d.1c 重复授权

- nopt 把多次出现的未声明开关收集为数组。保留原始参数用于打印，仅在构造执行配置前[合并全部明确为真的授权](Vnpm/Arborist/Plan.lean)。空数组、嵌套值、字符串、null 或任一反对项均不能开启绕过。
- [76 组重复输入](scripts/check_arborist_hooks.py)同时检查两侧原始运行及同路径的原版显式布尔控制。12 组全真重复允许执行，64 组触发单列的拒绝差异。原版即使两次明确传入 false 也会放行，因为非空数组具有真值。
- [6 条定理](Vnpm/Proofs/RepeatedGrants.lean)从原始参数到执行开关核对非空全真要求、任何非真值的否决以及其他开关不变。

### P11.12c.3d.2 脚本失败、可选分支与回滚

- [错误报告](Vnpm/Runtime/TreeScripts.lean)保留首个不可处理的失败、命令、参数、状态、信号、前后台输出、事件、包和目标路径。捕获内容和命令字段经过脱敏。缺失解释器单独报告系统调用和启动参数。无 JavaScript 虚拟机栈的地方不生成 JS 帧。
- [可选分支判定](Vnpm/Runtime/BuildScripts.lean)只允许删除经检查的可选分支。前台依赖脚本收到信号时先等待[事务](Vnpm/Runtime/TreeReify.lean)清理和报告，再传递原信号。提交后的项目 dependencies 系列脚本失败保留已发布的结果。脚本自行向工作目录写入的内容不属于依赖替换事务。
- [602 组](scripts/check_arborist_rejections.py)覆盖 538 组本地和 64 组注册表，核对返回状态、信号、失败日志、原版两份完整调用栈、未完成计时器、文件及请求。512 组对齐。另 90 组原版保留新建的链接和父目录，vnpm 撤销这两项。预置了原链接的对照要求两侧保留原链接。
- [11 条定理](Vnpm/Proofs/ArboristRejection.lean)覆盖继续安装的充要条件、可选闭包全部可写且排除工作区与根、终止信号及首个错误的保留、前后台流和失败字段。该阶段通过显式日志级别隔离计时，默认 silly 和完整计时另见 P11.12c.3e.1。

### P11.12c.3e.1a 安装计时

- [普通安装](Vnpm/Runtime/InstallTree.lean)和 [linked 安装](Vnpm/Runtime/Linked.lean)在执行路径上用单调时钟采样。按项目目标计算相对链接，在私有目录准备好再发布。外部日志用原版阶段名。retireShallow 计量替换计划和冲突检查，createSparse 计量私有暂存区创建，unretire 包括事务替换，build:link 的各参与者包括等待整个批次的时间。两侧实际算法不同，耗时不可直接按步骤相减。
- [回滚计时](Vnpm/Runtime/Transaction.lean)保留逆序操作，将从暂存区移回的内容计入 restore，其余操作和清理计入 cleanup。所有操作成功且暂存区清理完毕后才上报。[中断测试](Tests/Transaction.lean)核对每个位置的恢复状态、耗时上界、通知次数和回调自身抛错。
- [428 组差分](scripts/check_arborist_timing.py)核对单调时钟范围、串行子阶段之和、并行子任务上界、诊断和文件。首次假设所有更新均可成功，发现 4 组已安装项目必须读取未缓存的注册表数据。保留这 4 组的 ENOTCACHED 和原版两份调用栈，再增加 4 组本地和 4 组回环注册表成功对照。共 364 组成功，另 60 组脚本失败中 12 组有已记录的链接回滚差异。
- [8 条定理](Vnpm/Proofs/InstallTiming.lean)证明实际逆向移动分类、耗时不重计、两类累计量不减，以及项目保存计时与清单和锁文件写入策略的关系。不对操作系统时钟本身作保证。

### P11.12c.3e.1b 安装与移除日志

- [移除计划](Vnpm/Runtime/Retirement.lean)从实际差异中选择没有更上层变化的旧节点，列出包和可执行文件。按上游 retire-path.js 给逻辑目标加路径摘要标签，重名项只列一次。实际备份保留在[私有暂存目录](Vnpm/Runtime/Transaction.lean)的随机文件名下，标签仅作长度受限的后缀。日志中的 moves 表示逻辑计划，不能当作恢复文件的位置。删除缺少入口的包时也需创建 .bin 父目录，保留目录安全检查。
- 执行路径补充弃用警告与可选失败日志。普通依赖报告新增的失败闭包，linked 布局包括实际出错的存储位置和受影响的逻辑链接。默认日志、彩色输出和日志文件中的 V8 堆信息用 Node 单独读取的限制核对。安装本地目录触发额外构造，静默写文件与显式启用计时分别验证其位置。
- [差分](scripts/check_arborist_retirement.py)覆盖 224 组本地、56 组回环注册表、120 组脚本失败及 6 组拒绝不安全入口。24 组失败有前述链接回滚差异。[8 条定理](Vnpm/Proofs/Retirement.lean)检查移除选择、入口列表、标签来源和上界、失败报告范围、私有备份名。另有[同名文件和回滚测试](Tests/Transaction.lean)。

### P11.12c.3e.2a 快速审计的清单与地址

- [直接选项](Vnpm/Arborist/Plan.lean)保留缺省审计、单次禁用和预演行为。多次开关必须全是真值。单独的审计地址仅用于压缩清单的 POST，安装和公告元数据仍从各自选定的注册表取得。拒绝含认证信息、查询、片段或格式无效的审计地址，启动日志也隐藏这些值与认证字段。linked 在读取打包依赖后对逻辑树作审计。
- [262 组检查](scripts/check_arborist_quick.py)有 60 组离线、40 组重复开关和对照、118 组请求策略、44 组双注册表及隐私检查。逐字节比较请求，另外解压清单核对版本、工作区、根和 omit。离线、只有根、只有链接等情况的空报告不能解释为安全结论。
- 原版将多次 `--no-audit` 收集为数组后仍会提交清单。单列 20 组离线额外计时和 12 组回环请求。vnpm 遵守禁用开关。另 8 组无效目标只检查 vnpm，验证两个回环服务均未收到请求、锁文件未写且合成敏感值未出现在终端和文件中。
- [13 条定理](Vnpm/Proofs/ArboristAudit.lean)连接执行配置、禁用、目标选择、离线不变性、日志脱敏及清单预览与实际发送。首次 190 组计时和 128 组报告探测显示在线返回与解包并行，公告引起的包元数据请求也会和归档请求竞争，另列在以下两项。

### P11.12c.3e.2b 快速审计的并行与等待

- [审计任务](Vnpm/Runtime/InstallAudit.lean)在独立入口并行发送确实有内容的清单。后台只查询和记录网络事件。主流程在共享缓存内容被读取或替换前接收事件并继续处理报告。没有这些读写时，安装可以先保存项目。成功、返回命令错误、抛出异常均执行等待，重复读取结果不重发请求。报告计时包含等待主流程接收所用的时间。npm 命令层保持已有同步策略。
- 原版同一输入 1,024 次观察表明并发记录和额外公告元数据请求均可能交错。空报告 650 次复测中 596 次直接一致，54 次只有审计与安装日志的相对时序不同。保留原始流，[130 组自然并发](scripts/check_arborist_parallel.py)逐次记录有差异的位置，要求启用的 POST、报告、阶段计时按顺序出现且符合父阶段边界，独立比较两条分支所有字节，其他输出、文件和请求顺序不变。另 18 组由模拟服务等到完整锁文件后才返回，原样对比两侧结果且文件内容必须与退出时一致。
- [7 条定理](Vnpm/Proofs/QuickTask.lean)检查父流程实际使用的任务领取、排他、结果可见性和失败保留。[中断测试](Tests/QuickAudit.lean)覆盖安装和任务各自成败、重复读取和递归等待。假设只有父流程操作任务状态，调度与子进程退出仍由运行时负责。

### P11.12c.3e.2c.1 公告与元数据缓存

- [计算器](Vnpm/Runtime/AuditGraph.lean)区分按包名复用的结果和调用方传入的包文档。后者的键保留地址和完整或精简格式。计时覆盖计算、磁盘行读取、包文档、加载和有变化才做的写入，日志中的公告 ID 单独脱敏并转义控制字符。上游同时等待磁盘与网络，vnpm 在缓存未命中时先读本地公告，包文档计时包含此等待。
- [106 组直接入口测试](scripts/check_arborist_advisories.py)包括 8 组关闭安装保存与计时的严格对比，24 组两种缓存写入方、两种读取方及版本范围变动的重复请求，74 组单公告诊断。最近 74 组中 45 组直接一致，其余有交错差异。要求解析先完成、POST 先于审计 GET，两个请求和并行归档的各自字节完全一致。日志保留终端样式和换行，检查每个分支所有字节、独立缓存读取、时长边界及原始位置。公告索引的内容和 ID 另行计算核对。并发排序没有固定保证。
- [7 条定理](Vnpm/Proofs/AuditDocument.lean)约束实际文档选择、清单外请求拒绝、两级缓存与事件、格式键不相交。不保证 HTTP 传输、缓存文件和时钟本身无误。

### P11.12c.3e.2c.2 快速审计拒绝与诊断

- [审计错误](Vnpm/Audit/Diagnostic.lean)区分 HTTP 状态、无效 JSON、请求错误，实际尝试次数来自客户端。[独立入口](Vnpm/Arborist/AuditError.lean)保留身份挑战、HTTP 状态、错误码、方法、URI、响应体和包标识，非 JSON 正文按字节显示前 50 字节。只记录允许公开的响应头，对已知敏感字段和控制字符做保护，再从处理过的正文计算摘要。
- [400 组差分](scripts/check_arborist_diagnostics.py)覆盖 401、403、404、5xx、空响应、错误 JSON、通知和空公告列表。首轮发现 6 份终端栈额外含有 reify.js 第 309 行。这里等待已经提交的报告，是否出现取决于哪个分支先完成。逐个核对完整 JS 栈、条件调用点和可见时序，vnpm 不生成 JS 调用栈。最近 144 组直接一致，146 组单列栈，110 组存在日志交错，完整检查两条路径和全部请求。不影响非修复安装成功返回。
- 另外 42 组独立的合成响应测试检查未显示 Cookie、令牌、嵌套认证字段、私有响应头或原始控制序列。[9 条定理](Vnpm/Proofs/AuditDiagnostic.lean)约束诊断的响应来源、计数器、字段隐藏和控制字符。不能判断任意自由文本是否含有业务秘密。

### P11.12c.4a 独立审计

- [Arborist.audit](Vnpm/Runtime/TreeAudit.lean)默认从虚拟树读取，显式关闭 packageLock 后解析理想树。工作区、根、omit、全局拒绝、离线和审计禁用均在发送前判定。显示[独立报告](Vnpm/Arborist/AuditReport.lean)中的公告、范围、节点和顶级项目。即使出现公告或端点不可用，命令也可能以 0 退出。禁用、离线和空清单均不能解释成项目安全。
- [685 组检查](scripts/check_arborist_audit.py)的主集有 546 组直接一致、32 组加载失败、24 组查询失败及 6 组并行计算。对照两份 JS 错误、终端与文件日志、缓存条目、请求和副作用。修正测试初稿中 Node 模块入口路径漏写的 modules 层。两条公告共享包文档时分别检查两条读、计算和写入顺序。嵌套依赖的 404 回退保留原来的精简文档键，再次检查内存缓存后请求完整文档。
- 另有 57 组异常响应和 20 组请求策略检查。3 组原版会读取报告中清单之外的包，vnpm 拒绝并保留原始请求记录。6 组重复开关仍采用禁用优先。4 组混合清单或不可信包名只验证 vnpm，必须在读取任何公告包元数据之前拒绝。[13 条定理](Vnpm/Proofs/TreeAudit.lean)检查显示来源、顶层分组、清单与发送条件、链接目标和整份响应的包名边界。多条不合法记录的异常优先级及所有事件交错仍未证明。

### P11.12c.4b.1 独立审计修复

- [修复入口](Vnpm/Runtime/TreeAudit.lean)使用同一份公告分析、替换约束、依赖放置和写入事务。仅显式 force 可以越过根或工作区声明的范围。无锁模式沿用首次审计前构建的理想树。预演保留初次报告，已被替换的节点显示为脱离原路径；实际安装显示重新查询的结果。[10 条定理](Vnpm/Proofs/TreeRepair.lean)检查授权、候选来源、脚本权限保留、审计禁用与两次报告的来源。
- [334 组命令行检查](scripts/check_arborist_fix.py)逐条核对两次 POST 的版本清单、元数据请求、归档、缓存、完整日志与保存内容。一次运行中 250 组直接一致，54 组只有第二次审计日志与解包或保存日志交错，分别核对原始行、位置、分支顺序及嵌套耗时。20 组关闭审计仍修复后因空报告失败，10 组离线未缓存，另验 JS 错误栈。初稿误将 quiet 视作静默，已按 warn 级别在固定版本的强制修复场景断言完整警告。
- 上游把非空字符串和参数数组都视作真，例如 `--fix=0` 或重复 `--no-fix`。vnpm 仅接受单个或一致重复的布尔真。21 组分歧同时对照上游显式许可和显式拒绝。12 组初次请求期间改写清单、项目锁、隐藏锁和 Yarn 锁，vnpm 检查快照并拒绝覆盖。预演显式保存也检查快照。测试不证明文件系统具备原子隔离能力。

### P11.12c.4b.2a 两次查询与发布前校验

- [查询处理](Vnpm/Runtime/InstallAudit.lean)区分未收到可解析报告与收到不合法的公告。首次或再次查询的 HTTP 错误和无法解码的 JSON 仍按上游记录并继续，不宣称无风险。独立修复收到损坏公告时必须以失败退出。此前在第二次查询只保留错误，未阻止写入。现在在解包准备、单写锁与 linked 路径检查结果，拒绝清单外的包，先检查整份报告，再允许元数据查询。保留普通快速审计的交错与 npm audit fix 的退出策略。
- [216 组对照](scripts/check_arborist_reaudit.py)交换两次查询的 503、无效 JSON、空报告和另一条公告。最近两轮均有 78 组直接相同、54 组单独核对 JS 栈、84 组存在保存计时与报告日志交错，逐条检查位置和内容。
- 另有 66 组拒绝路径。上游收到无效公告时可能抛出未处理的 Promise 错误，也可能在已写锁后捕获。对照原始请求、调用栈和写入内容，保留自然并发用例，另用 6 组延迟响应确保覆盖后一路径。24 组额外或混入包名时原版会另行查询，vnpm 在提交前拒绝。核对两种安装布局中整个项目与初始文件一致。[8 条定理](Vnpm/Proofs/Reaudit.lean)检查报告来源、清单约束和同步、并发错误的判定。未对跨进程时序给出证明。

### P11.12c.4b.2b 可用版本与选择错误

- [实际选择器](Vnpm/Registry/Pick.lean)保留失败点的条件。指定时间早于标签发布时间时，按该标签的目标版本构造上界，诊断显示新的范围。独立命令选择默认版本使用 `--default-tag`，直接传 `--tag` 不会覆盖它。仅保留[诊断所需字段](Vnpm/Registry/PickDetail.lean)，输出前处理凭据。[10 条定理](Vnpm/Proofs/PickDetail.lean)覆盖版本来源、空候选、时间回退、默认标签与展示前缀。前 100 项的显示上限不参与选版。
- [483 组独立命令](scripts/check_arborist_picker.py)含 ETARGET 245 组、ENOVERSIONS 162 组、E403 38 组与成功 38 组。分别检查 JS 栈、已有完整元数据时缩短的调用栈、日志、请求、缓存和文件。另有 72 组 1 至 257 个版本的范围及标签对照，验证 100 与 101 项的边界及实际选择最后一项。6 组使用虚构敏感值核对上游原文和 vnpm 脱敏后的错误及日志。

### P11.12c.4b.2c 审计树的标记与替换来源

- [求解结果](Vnpm/Runtime/Reify.lean)继续用重新计算的依赖标记核验和安装。对先读入虚拟树且没有换包的修复，最终展示和序列化沿用匹配节点的标记，包括未写 dev 或 peer 的锁。实际可达性仍由求解器确定。初查 96 组中 35 组有差异，调整后 96 组全同。[9 条定理](Vnpm/Proofs/AuditLabels.lean)覆盖标记来源、可达性、边和节点不变性、已变更和非审计分支、未声明或元数据不匹配的替换拒绝。
- [192 组对照](scripts/check_arborist_labels.py)含开发、可选、同伴及普通依赖，核对不同标记和根声明过期时的原始文件与日志。最近一轮 146 组直接一致，46 组仅二次请求与保存或解包的日志交错。测试初稿以为带 `--save` 的预演会重写项目锁，实测普通布局指向隐藏锁。补充断言目录不存在时两份输入逐字节不变，另加 48 组目录已存在时普通及 linked 布局的保存目标和内容。
- 18 组 `--force` 对照仅含模拟包。上游遇到别名会另加真实包名的依赖，遇到不符的清单名会向额外路径发起查询。vnpm 都在原始清单和第一次元数据请求后以 EAUDIT 拒绝，保留项目原状。

### P11.12c.4b.2d 修复失败与清理边界

- [依赖清理](Vnpm/Install/Retention.lean)核对索引和节点位置一致。实际退役前再排除整个项目和工作区。[7 条定理](Vnpm/Proofs/RetireOptional.lean)检查可选分支闭包、根不能被丢弃、错位索引、父位置以及路径分量的限制，不假设文件系统没有竞态。[单测](Tests/Retention.lean)保留原有 9 个事务中断点，增加根标记、错位索引、工作区和父子同时失败。
- [224 组修复对照](scripts/check_arborist_repair_errors.py)用合成归档和受控脚本比较校验失败、依赖构建回滚、根依赖脚本失败后的写入。最近一轮 33 组直接一致，86 组另核 JS 栈，89 组有第二次 POST 响应和解包日志交错。info 级别下观察到响应与缓存提示互换，固定前后两次请求的边界，保存位置，逐行检查两条序列。
- 16 组 linked 摘要差异。原版将版本为 5.0.0 的测试归档安装到 1.1.0 的目录中，vnpm 校验重试后拒绝必需包、舍弃可选包。可选包的父目录仍存在，已纠正测试初稿关于父目录一并消失的假设，逐项核对两级空目录并确认无包文件或链接。与上游可选脚本失败路径相同，linked 隐藏锁仍可能包含未安装的可选包元数据。
- 另在隔离探查中观察到 9 组与实际依赖关系冲突的锁标记配合脚本失败后，上游的临时项目目录消失，写锁报 ENOENT。没有把这类清理行为移植到 vnpm。27 组仅运行 vnpm 的保护测试核对原始脚本错误、清单、锁和项目及模块中的哨兵文件逐字节保留。

### P11.12d.1a 库调用与资金来源

- 新增开发目标 [vnpm-api](Api.lean)，由[工作区适配器](workspaces/bridge.cjs)按固定相对位置调用。单请求使用标准输入、输出，按 UTF-8 JSON 双向限制 64 MiB。传递有限环境字段，拒绝非法版本、多帧或无法解码的输入。无回退实现。不包含在 Linux 命令行包中。[证明清单](docs/PROOFS.md)覆盖第五个驱动入口。
- [首批函数](workspaces/libnpmfund/lib/values.js)保留 JS 对象、不连续的数组和短路求值。Node 负责内置 URL 解析与 JS 取值，向 [Lean](Vnpm/Api/Funding.lean)传入类型、协议和主机是否存在。Lean 决定哪些项生成新对象、沿用原引用、留空以及 HTTP 来源判定。单独调用验证函数时按实际访问的数组元素启动子进程，长数组开销尚未优化。这一阶段只接入两个内部函数，包总入口待依赖树实现后一起验收。
- [351 组值对照](scripts/check_api_values.py)在固定提交的独立导出中分别调用原函数和适配器，比较原型、引用、稀疏数组、短路读取等。780 次进程调用检查路径、空参数及敏感输入未透传，17 组协议检查含超限、非法 UTF-8 和 5,000 项以上的跨块输入。[12 条定理](Vnpm/Proofs/ApiFunding.lean)覆盖有效请求来源、超限拒绝、返回标记区分、规范化与判定条件。未证明 JS、系统 I/O、URL 解析器和编码器的实现。

### P11.12d.1b.1 同步资金树

- [命令行与库](Vnpm/Graph/Funding.lean)共享遍历。先登记同层所有首次出现的包，再递归，沿用上游把包名和版本直接拼接成键的行为，包括碰撞。工作区可达集包含链接和目标，最后增加多余子节点。若集合为空，会取消过滤。
- [Lean](Vnpm/Api/FundingTree.lean)决定计数、节点引用、子树提升与尾部合并。[JS](workspaces/libnpmfund/lib/tree.js)把依赖图映射成有限引用表，按计划恢复调用方对象、空原型、属性顺序和可枚举的 Symbol。工作区选项复用 [Arborist 参数检查](Vnpm/Api/TreeOptions.lean)。本阶段假设输入图和属性在读取期间稳定，未验证任意 getter 的求值顺序、超限深图、异步读取或完整 Arborist 实例行为。
- [678 组同步对照](scripts/js/funding-tree.cjs)含循环图、同名多版本、键碰撞、祖先提升、链接、工作区、原型和调用者选项变化，逐次比较错误、事件、对象属性及引用共享。另测非法引用表。[13 条定理](Vnpm/Proofs/FundingTree.lean)覆盖直接依赖的首次登记、成员集、计数与唯一性、工作区排除、记录表长度、提升、只计数响应与缓存事件前提。没有声称整个递归遍历已证等价。

### P11.12d.1b.2 实际资金树与 JS 入口

- 构建 `lake build vnpm-api` 后可用 `require('./workspaces/libnpmfund')` 在开发树调用四个公开函数。[入口](workspaces/libnpmfund/lib/index.js)保留调用者的 actualTree、选项及 Promise 边界。[Lean 读取](Vnpm/Runtime/ApiFunding.lean)复用实际树、隐藏锁、全局、工作区、符号链接和缺失节点查找，向适配器提供名称、版本和资助字段及图引用。已限制清单字段，资助对象的内容仍由包作者控制。
- [218 组对照](scripts/check_api_read.py)中 70 组预期错误。另有 24 次并发读取、两轮扩展拒绝及完整文件系统不变检查。连续重跑四轮通过。全局读取按单个 libuv 工作线程的顺序建边，过期锁和普通文件的并发报错也固定同样设置，两侧逐项比较，见[记录](docs/UPSTREAM.md)。[10 条定理](Vnpm/Proofs/ApiFundingRead.lean)覆盖投影字段、边及其重排、根链接、错误属性与禁用代码执行宿主。
- [TAP 验证](scripts/api_tap.py)在私有网络内临时导出固定提交，只替换原测试对入口的导入。原版的 1 份文件和新增的 2 份测试同时通过，保留原有覆盖率配置。JS 适配器五份文件的四项覆盖率为 100%。原版自身也在另一份导出通过。这些数值不表示 Lean 的语义或证明覆盖率。
- 范围仍有限。自定义根与文件系统回调等待 Arborist 对象接口。在只读资金查询中不执行项目扩展，未忽略的非空扩展会报 ENOTSUP。还未证明各平台 I/O、JS getter 求值、竞态、流编码或大型输入超限后的完整兼容性。

### P11.12d.2a 组织和团队请求

- [请求计划](Vnpm/Api/Request.lean)区分缺省值、字面量、调用参数和选项引用。[组织和团队](Vnpm/Api/Membership.lean)复用 CLI 路径及方法，按库接口单独校验角色重载、团队格式与返回类型，保留传给发送层的描述和成员对象。真实网络、同步与异步时序、流式解析等待下一步。
- [1,705 组对照](scripts/js/membership-plan.cjs)在原版导出中只替换网络传输，涵盖 268 组参数错误和 18 组路径保护。上游拼出含独立 `.` 或 `..` 段的资源路径，vnpm 在 URL 归一化前拒绝。其余逐项核对选项、方法、内容、映射器及抛错。[11 条专项定理和 1 条通用引理](Vnpm/Proofs/ApiMembership.lean)核对参数与路径条件、选取选项与成员引用的位置，以及 CLI 和库的团队请求路径与方法。

### P11.12d.2b.1 传输依赖与请求范围

- 运行 `python3 scripts/api_runtime.py` 从固定 Git 导出离线提取 make-fetch-happen 16.0.1、minipass 7.1.3、jsonparse 1.3.1 及传递依赖，共 40 个，位于 `.lake/build/lib/vnpm-registry`。不安装 npm、npm-registry-fetch、npm-package-arg 或 Arborist。[加载器](workspaces/provider.cjs)核对整个目录摘要及文件类型。开发目录与 Node 仍是信任边界，未解决验证后被替换或调用者预先修改模块加载器的情况。
- [Lean 规划](Vnpm/Api/Transport.lean)选定注册表，检查同源和路径范围，逐级选择鉴权方式，区分离线和在线缓存优先级。JS 仅传递凭据选项的键名与存在性，[Node 端](workspaces/registry-options.cjs)在选中后组装真实字段，不传递令牌、密码、证书内容。请求中的用户自定义 URL 与包名仍需由调用者避免嵌入秘密。
- [526 组请求对照](scripts/js/registry-options.cjs)在原版传输前截获请求，复查方法、URL、头、证书和缓存参数，含 20 组额外的离线限制，535 帧核对模拟秘密未进入参数、标准输入和子进程环境。拒绝 3 种异常运行库布局。[12 条定理](Vnpm/Proofs/ApiTransport.lean)覆盖选择条件、匹配优先级、请求范围与离线写许可。不含网络行为的等价证明。

### P11.12d.2b.2 HTTP 响应、重定向和挑战

- [Lean 响应规则](Vnpm/Api/HttpReply.lean)在每次跳转前检查两个端点、路径前缀、端口和凭据选择，控制方法变化和跳数。也负责认证挑战排序、错误信息、状态与日志。[JS 传输](workspaces/registry.cjs)连接固定的 make-fetch-happen，使用手动重定向，保留 JSON、字节、gzip、缓存与调用方提供的验证码回调。仅支持当前接口使用的请求体，尚未适配任意流式请求体或所有代理。
- [回环差分](scripts/js/registry-http.cjs)在独立网络命名空间逐个比较 140 组结果、请求头、请求字节、重试、缓存读写互通、日志与错误属性。另有 32 组防护。离线时不允许写入或连接，越出注册表目录或更换凭据的跳转报 EUNSAFEREDIRECT，读取也受限。原版在部分情况下继续请求。[10 条定理](Vnpm/Proofs/ApiHttpReply.lean)核对实际跳转结果、许可、方法和 OTP 条件，未证明 Node 传输或响应解析器本身。

### P11.12d.2b.3a 流式响应

- [Lean 选择表](Vnpm/Api/Stream.lean)为每个流生成组织键值对、团队列表、简要或详细搜索的处理规则。[Node 适配器](workspaces/json-stream.cjs)根据解析栈的深度与首键查表，逐个值发出，保留调用方的映射函数、日期、头尾事件与 Minipass 暂停恢复。仅覆盖本组库实际使用的路径语义。
- [557 组对照](scripts/js/registry-stream.cjs)核对分块位置、事件、错误、空值、嵌套、逐字节 UTF-8、映射函数和 16,384 项的批量交付。另有一组保护将 `__proto__` 作为自有数据键，不允许远端 JSON 改变返回对象的原型。[9 条定理](Vnpm/Proofs/ApiStream.lean)证明实际下发表的深度截断、发出条目的条件、元数据和接口标签。解析器行为和内存使用尚无形式化保证。

### P11.12d.2b.3b 组织和团队库

- 先构建 `lake build vnpm-api` 并运行 `python3 scripts/api_runtime.py`，从开发树加载 [libnpmorg](workspaces/libnpmorg/lib/index.js) 和 [libnpmteam](workspaces/libnpmteam/lib/index.js)。公开成员的参数个数、名字和类型在对照中核实。同步参数校验、延迟执行、删除返回值、成员与清单原型、可收集和逐项读取的流均使用前面的 Lean 计划。上游 `team.edit` 明确抛出的未实现错误保持一致。
- [回环测试](scripts/js/membership-live.cjs)对照 319 组，含请求和重试、抛错时机、HTTP 错误、成员与角色、映射回调、分片和暂停恢复。三种分片响应均等待客户端读到第一条记录才继续，另有 28 组防护。原版库和 vnpm 分开执行 [TAP](scripts/api_tap.py)，两包各 1 个原测试文件，适配器各加 5 个测试文件，四项 JS 覆盖率均为 100%。
- 预演仍在开发树中。以上不含发布、真实网络、任意原型访问器、未绑定的回调异常或所有取消时序。对端不能利用返回数据的 `__proto__` 键覆盖对象原型。离线缓存预检修正及测试记录见[上游地图](docs/UPSTREAM.md)。

### P11.12d.2c.1 权限库

- [libnpmaccess](workspaces/libnpmaccess/lib/index.js) 接入七个异步入口，使用[权限计划](Vnpm/Api/Access.lean)解析包名、版本、别名、原始描述对象和团队。只有 `getPackages` 的 E404 具有一次用户查询回退。MFA 三种请求体沿用 CLI 的 `Setting.body`，权限值仍由调用者提供。开发构建和运行库安装步骤与组织库相同。
- [820 组回环差分](scripts/js/access-live.cjs)核对七个方法的参数和错误、作用域注册表、请求顺序、URL、头、内容、返回值与日志。另有 49 组保护及 25 组双边差异。原版可能以缺失包名请求 `/package/undefined/access` 或不含 `package` 的变更，以残缺团队标识发 DELETE，或在离线无缓存时联网。vnpm 均在发送前拒绝。
- 原版 TAP 和适配器 TAP 分开通过，后者包含 1 个原始测试文件与 4 个新增文件，JS 四项覆盖率均为 100%。[10 条定理](Vnpm/Proofs/ApiAccess.lean)核对注册表来源、包名、团队段、计划中的回退范围、MFA 与变更字段。未证明调用者 getter、代理对象、序列化副作用与所有异常求值次序。

### P11.12d.2c.2 搜索库

- [libnpmsearch](workspaces/libnpmsearch/lib/index.js) 提供异步收集与流式入口。[Lean 查询](Vnpm/Api/Search.lean)和 [CLI](Vnpm/Registry/Search.lean)共用四种显式排序与默认权重。对 JS 输入保持嵌套选项先合并、外层覆盖和显式 undefined 的语义。参数值留在 Node 端，由调用者对象和 URLSearchParams 负责转换。
- [660 组回环对照](scripts/js/search-live.cjs)含多值查询、权重、类型、普通与详细日期、头尾元数据、响应错误和必须在下一块前交付首条的测试。另有 16 组离线、跳转和异常元数据保护。映射函数抛错或缺少 package 时在流上发出错误。保留首个错误，尚未验证各类读取取消和继续消费的行为。
- 原版 TAP 和适配器 TAP 分开通过，后者含 1 个原文件和 4 个新增文件，四项 JS 覆盖率均为 100%。[11 条定理](Vnpm/Proofs/ApiSearch.lean)核对权重覆盖、默认值、字段顺序、查询计划与流选择。CLI 的归一化和输出过滤只在 CLI 路径中执行。

### P11.12d.3a.1 版本库决策

- [版本计划](Vnpm/Api/Version.lean)和 CLI 共用 [选版](Vnpm/Package/Bump.lean)、[事件顺序](Vnpm/Lifecycle/Version.lean)及 [Git 参数](Vnpm/Package/GitPlan.lean)。JS 传递字符串和类型信息，错误对象保留调用者给出的原始参数。即便没有对应脚本，库仍通知脚本运行器。
- [735 组差分](scripts/js/version-plan.cjs)含 351 个成功和 384 个错误，对比选版、事件参数、从标签提取版本、工作区状态、提交和标签参数。原版用记录式的文件、Git 与脚本依赖。此步仅覆盖决策，尚未接入真实写回或外部进程。
- [14 条定理](Vnpm/Proofs/ApiVersion.lean)及[共享选版定理](Vnpm/Proofs/Bump.lean)检查库与 CLI 的成功结果、默认拒绝同版、事件相对顺序、Git 许可与参数。

### P11.12d.3a.2 版本库的 JSON 文件

- [读取和写入](workspaces/document.cjs)在 Node 使用原生 JSON 的数值、属性、Symbol 和序列化语义。Lean 计算[原始布局](Vnpm/Package/Format.lean)、错误位置与上下文、换行、大小限制和[写入许可](Vnpm/Api/Document.lean)。混合换行按连续的 LF 或 CRLF 处理，记录完整缩进，CLI 和 JSON.stringify 写出至多 10 个字符。
- [文件对照](scripts/js/version-documents.cjs)含 383 组，覆盖 80 个失败、UTF-16 位置、BOM、重复键、非有限值、原始字节、权限、缺失文件、两次原地更新。5 组改动、替换、删除、符号链接和硬链接中，原版继续写入，vnpm 拒绝。另有 5 组独立防护。
- [10 条定理](Vnpm/Proofs/ApiDocument.lean)检查缩进长度、换行、文件身份和内容判断、拒绝路径及输出大小。文件描述符和元数据来自 Node，写前复查目录项与描述符。更新保留 inode，未证明跨进程的原子性或中断恢复。限制针对读入后在同一路径写回同一对象的情况。

### P11.12d.3b.1 库调用的脚本环境

- 从[固定提交提取进程依赖](scripts/child_runtime.py)，仅带 `@npmcli/promise-spawn`、`node-gyp` 的 21 个依赖及 vnpm 自己的入口脚本，使用前验证完整目录摘要。未安装到系统中。开发时用 `python3 scripts/child_runtime.py` 准备工作区。
- JS 提取调用方的 PATH、包字段和词法父目录。[Lean 环境](Vnpm/Api/Hook.lean)复用 CLI 的字段展开、命令标识和搜索路径，保留相对目录的查找边界。[对照](scripts/js/hook-env.cjs)检查 408 份环境、10 条 Git 传输输入、3 种运行时损坏及敏感字段未进入子进程协议。此处未启动用户脚本。
- [12 条定理](Vnpm/Proofs/ApiHook.lean)验证环境中固定字段、无关输入、父目录解析、绝对路径下与 CLI 的关系、Git 参数保留与探测范围。Node 的对象访问、POSIX 路径枚举及系统调用仍属信任边界。

### P11.12d.3b.2 版本库入口与原版测试

- [libnpmversion](workspaces/libnpmversion/lib/index.js) 传递调用者的原始对象，按 Lean 的决定执行钩子、清单更新、可选锁更新和本地 Git 操作。未写成锁或未获 Git 许可时不添加锁。版本脚本以受信任的调用方工程为边界，沿用 `ignoreScripts`，调用前应确认脚本和 Git 钩子的来源。
- [公开入口](scripts/js/version-live.cjs)核对 212 组含 82 组失败，另有 4 组脚本改写、删除、替换或硬链接清单后 vnpm 保留现场。原版会继续覆盖。读取快照对调用者自行构造的包对象没有先前磁盘内容的保证。[96 组 Git 对照](scripts/check_api_git.py)含 42 组失败，比较 stdout、stderr、进程退出、脚本、文件、状态、索引、引用与完整对象库。
- 原版 TAP 8 个文件，适配器 TAP 8 个原文件及 4 个新增文件，检查 9 次导入、16 个文件摘要和 17 个 JS 文件的四项 100% 覆盖。细节见[上游地图](docs/UPSTREAM.md)。未实际签名或执行外部仓库钩子。JS 文件、Git、进程与异步对象行为仍需运行验证。

### P11.12d.4a 归档字节协议

- 开发入口 `vnpm-api --binary` 接收[两个大端长度、一个 JSON 信封和原始字节](Vnpm/Api/Wire.lean)。元数据上限 64 MiB，内容上限 512 MiB，逐段读取，拒绝截断和尾随字节。[JS 桥](workspaces/binary.cjs)使用校验后返回的字节，避免把调用者可继续改写的原始缓冲区用作校验结果。
- [归档检查](Vnpm/Runtime/ApiWire.lean)通过已有摘要接口计算或对照最强 SRI，也可直接读取包清单。[13 条定理](Vnpm/Proofs/ApiWire.lean)覆盖编码、大小、帧完整性、失败时无二进制数据、成功时字节和已校验输入一致。摘要实现、进程 I/O 和流的结束由运行时保证。
- [二进制对照](scripts/js/binary.cjs)含 264 次成功、130 次拒绝、17 个无效请求和 6 次与原版归档清单的比较，包含多项 SRI、六种算法、NUL、非 UTF-8、跨缓冲区和大于 16 MiB 的输入。

### P11.12d.4b.1 目录归档与来源选择

- [来源方案](Vnpm/Api/Pack.lean)解析包名、别名、Git、URL 与本地来源，区分显式目录与后继请求。[目录接口](Vnpm/Runtime/ApiPack.lean)复用 CLI 的规范化、实际树、捆绑覆盖检查、忽略规则与 tar 写入。调用方提供的树和非空项目扩展会被拒绝。
- [JS 适配层](workspaces/pack-source.cjs)保留包对象的换行与缩进 Symbol，用 Node zlib 进行可移植 gzip 压缩并当场解压对照，交回 Lean 做摘要。[707 组对照](scripts/js/pack-source.cjs)包含 176 组失败，110 个实际归档逐字节、属性和日志相符，另有 8 组独立防护。网络来源在此只检查计划。
- [11 条定理](Vnpm/Proofs/ApiPack.lean)检查来源许可、钩子范围、输出名、捆绑拒绝条件与名单、tar 上限及可读回内容。目录扫描假设文件树稳定，尚未覆盖调用方脚本、缓存或写盘。

### P11.12d.4b.2 归档保存与缓存互读

- [写入许可](Vnpm/Api/PackStore.lean)检查显式 `dryRun: false`、绝对目录和单文件名，重新校验到达进程的字节，只有带 SRI 证据的任务才进入[写入接口](Vnpm/Runtime/ApiStore.lean)。CLI 与库共用暂存并原子替换单个文件的实现。缓存读取核对内容地址，写入通过现有 cacache 接口。
- [125 组对照](scripts/js/pack-store.cjs)含 63 个文件错误、40 次跨实现读取，逐项比较文件、权限和缓存，索引时间单独核对写入区间及原始校验和。另验 26 个拒绝情形及一项硬链接保护。在稳定文件树假设下，拒绝符号链接和根目录目标，遇到硬链接仅替换目标目录项。
- [8 条定理](Vnpm/Proofs/ApiStore.lean)覆盖写盘许可、路径与缓存键、任务输入和完整性证据、摘要不符时无写入任务、成功响应不含额外数据。未证明内核文件系统行为和并发替换下的安全性。

### P11.12d.4b.3 目录钩子与重试

- [Lean 顺序](Vnpm/Api/PackSteps.lean)划分三段，由[目录入口](workspaces/pack-directory.cjs)执行。原始清单用于 prepack、文件命名和 postpack。重读的清单控制 prepare 和 bin 权限，再从磁盘选取实际内容。[脚本调用](workspaces/run-script.cjs)支持前台信号、管道输入关闭、输出捕获、参数、PATH 和调用方环境。仅可在受信任目录上启用钩子。
- [251 组对照](scripts/js/pack-live.cjs)覆盖 75 次失败、43 次成功写盘、4 份缓存、前后台和清单变化。另有两项链接保护。最初的附加参数用例把参数放在 shell 的 fi 之后，实测两个实现均报语法错误。保留原输入、退出码和流检查，另加接收参数的脚本检查成功路径。
- [15 条定理](Vnpm/Proofs/ApiPackSteps.lean)覆盖每一步许可、单次计划内无重复、顺序、拆分和重试范围。归档重试可能再次执行 prepare，沿用首次成功读取的钩子清单，重查实际文件。prepack、写盘、缓存和 postpack 不会因此重复。共享脚本执行器的版本库 TAP 仍通过全部 12 个文件和 JS 四项覆盖率。

### P11.12d.4c.1 字节校验与多摘要

- [字节检查](Vnpm/Api/PackDigest.lean)在实际归档上计算请求的算法和最强已声明算法，先核对大小，再检查最强算法下的备选值。保留原有摘要、选项和顺序，只补入原声明中没有的算法。[JS 接口](workspaces/pack-digest.cjs)仅用固定运行时中的 ssri 恢复错误属性的类型和对象引用。
- [688 组对照](scripts/js/pack-digest.cjs)包含 316 次预期失败，对照大小、算法、消息、错误对象和二进制内容。另验 6 种不支持的算法或无效输入，复跑目录来源和钩子。
- [9 条定理](Vnpm/Proofs/ApiPackDigest.lean)覆盖算法选择、实际测量清单、原声明保留、大小不符时的错误、最强摘要的匹配证据和成功返回的原字节。算法实现仍由已有系统库提供，不在证明范围内。

### P11.12d.4c.2 本地归档、二次读取和缓存

- [本地接口](workspaces/pack-file.cjs)只读常规文件并限制输入大小，通过文件描述符核对长度与变更时刻。首次将归档作为根请求读取清单，第二次按绝对路径应用非根来源策略，校验首次摘要后才返回或写盘。内存中处理 tar 条目，不运行包内脚本。缓存目录及父路径仍假设没有并发替换。
- [来源与缓存](Vnpm/Api/PackFetch.lean)核对解析后的类型和地址，按调用方偏好决定查询与回退。写入[缓存](Vnpm/Runtime/ApiStore.lean)时再次计算并核对，按首项测量值保存，索引只写实测摘要。返回值保留调用方的选项与同算法备选。原版可能删除损坏内容，vnpm 仅在重新获得有效数据时替换。
- [339 组对照](scripts/js/pack-file.cjs)含 120 次预期失败、33 次写盘、原始 tar、缓存损坏和两次读取间的替换或删除。错误的可枚举键顺序也检查。另验 8 种输入或缓存防护、6 个无效请求和 4 个差异。32 个拒绝流用例另做[默认线程池下的残留检查](docs/UPSTREAM.md#本地归档的流失败与临时文件)。原版跟随两种符号链接，vnpm 拒绝。两种损坏归档都报 `TAR_BAD_ARCHIVE`，vnpm 不伪造 JS 临时解包目录和 tar 日志。
- 最初把 `missing/p.tgz` 作为缺失文件传给隔离导出的原版，实际触发 GitHub 简写解析与失败的 SSH 尝试。测试运行在无外网的独立网络命名空间，使用空 HOME。保留两种简写，校验解析和禁用 Git 的错误，增加带 `./` 的本地路径以核对原计划的 ENOENT 和 ENOTDIR。
- [10 条定理](Vnpm/Proofs/ApiPackFetch.lean)覆盖二次地址与类型限制、非根许可、禁用钩子、缓存查询与回退条件，以及写入任务中原字节、索引和最强算法的匹配证据。检查单中的后续库编号按已拆分的阶段展开，保留全部接口目标。

### P11.12d.4d.1a 远端归档请求与响应

- [请求计算](Vnpm/Api/PackRemote.lean)复用镜像替换、pacote 请求头和摘要算法。区别调用方明确指定的 URL 与注册表返回的下载地址。后者离开所选注册表的协议、主机、端口或路径范围时不继承调用方的头、查询、凭据、客户端密钥或自定义代理。重定向仍逐跳核对范围与凭据选择。
- [传输接口](workspaces/pack-remote.cjs)限 GET、限制读取大小，在收到响应后交给 Lean 再验字节。无缓存且未指定摘要时，公开的 integrity 可为 null。底层 HTTP、TLS、事件和散列实现属于运行时信任边界。
- [314 组单次取包对照](scripts/js/pack-remote.cjs)含 72 次预期失败，检查原始请求头顺序和大小写、分块、压缩、重试、错误属性、日志与字节。另验 10 次拒绝跨域或跨凭据重定向、2 次拒绝无缓存的离线连接和 9 项保护。原版遇到这 12 个差异样例仍发送请求。服务器只在私有网络的回环地址监听。
- [11 条取包定理](Vnpm/Proofs/ApiPackRemote.lean)及[绝对地址范围定理](Vnpm/Proofs/ApiTransport.lean)覆盖原始目标、GET 限制、凭据范围、跨范围匿名、最强算法和请求头。

### P11.12d.4d.1b 远端归档的两次读取

- [首次检查](Vnpm/Api/PackReceipt.lean)解析包清单并记录本地 SHA-512。第二次读取保留公开的完整性字段，在返回或写盘前核对实际字节。公开字段为空、仅有较弱算法或列出多个摘要时同样核对。摘要由系统库提供，不能据此保证来源可信。
- [234 组对照](scripts/js/pack-download.cjs)含 48 次预期失败、57 次写盘和 12 次缓存互读，逐一核对 HTTP、日志、Buffer 属性、文件内容与权限。另有 2 项防护和 8 组读清单后归档被换掉的差异。原版会返回第二份，写盘时使用第一份的文件名。vnpm 报 `EINTEGRITY` 且不写出错误包。
- [7 条定理](Vnpm/Proofs/ApiPackReceipt.lean)覆盖首次成功的必要和充分条件、无效归档、拒绝替换、两次实测算法及摘要相等、最终返回字节来自第二次通过校验的输入。

### P11.12d.4d.2a 按名称获取注册表元数据

- [元数据请求](Vnpm/Registry/Metadata.lean)与命令行共用包名转义、请求头和内存缓存键。[接口](Vnpm/Api/Packument.lean)选择别名指向的真实包与作用域地址，限 GET。需要签名或首次简略响应为 404 时取完整字段，保持构造时的缓存键。重试前再次查询调用方的缓存。
- [适配层](workspaces/packument.cjs)只在未命中缓存时使用凭据。请求前保留原版默认子进程参数对 before 的日期检查。上游直接传字符串会触发 TypeError，指定自定义 npmCliConfig 时可以绕过这次日期序列化。首次对照发现这一点，单独核对失败、Date 和自定义配置。
- [347 组对照](scripts/js/packument.cjs)含 90 次预期失败、16 次缓存互读，核对原始请求、错误、日志、文件权限、内存缓存操作顺序及对象身份。另验 10 项保护、2 项离线差异。原版未配置磁盘缓存时仍连接，vnpm 在连接前报 ENOTCACHED。
- [8 条定理](Vnpm/Proofs/ApiPackument.lean)覆盖完整格式条件、重试条件、端点和包标识不变、缓存键、转义路径、GET 和凭据范围、危险请求头拒绝。

### P11.12d.4d.2b 选版结果、对象和错误

- [选版跟踪](Vnpm/Api/PackPick.lean)记录版本选择、bin 规范化和策略判断。[JS 适配](workspaces/pack-pick.cjs)在普通选择和策略拒绝时更新命中的清单，避让和越界选版时返回浅拷贝。错误保留调用方的日期和原始 dist-tags 引用。当前支持 JSON 元数据对象，未覆盖自定义代理、共享相同清单的多个版本键或序列化期间修改对象。
- [1,148 组对照](scripts/js/pack-pick.cjs)含 584 个失败和 86 个拷贝，比较原对象变化、嵌套引用、键顺序和错误，另验 7 个协议防护。首次对照发现空范围无候选时错误里的 wanted 应保留空串，缺失包名时的无效标签错误也不应拼入字符串 undefined。[共享选版器](Vnpm/Registry/Pick.lean)已区分用于匹配的范围、原始范围及缺失包名。
- [8 条定理](Vnpm/Proofs/ApiPackPick.lean)覆盖实际选版函数的等价关系、成功候选、策略限制、错误输出和原始清单位置等。另[证明无候选时保留传入范围](Vnpm/Proofs/PickDetail.lean)，保留原定理。证明不涉及 Node 的堆对象别名。

### P11.12d.4d.2c 注册表摘要合并与独立核验

- [合并](Vnpm/Api/PackClaims.lean)按共有算法的强度和交集判断冲突，公开字符串保留调用方顺序和备选值。传输后在同一批字节上分别核验调用方和注册表各自最强的摘要，另测 SHA-512 供写盘复验。每一边都须独立满足。只检查合并后的最强摘要可能掩盖另一边不符。
- 原版库会把没有任何算法分隔符的非空字符串当成没有有效声明，并忽略 shasum。[库接口](workspaces/pack-claims.cjs)只在无归档缓存、无落盘、无签名或证明要求时允许这种输入，仍核对调用方声明。没有可用声明时不声称真实性，公开字段不补造摘要。持久化、验证模式、未知算法和畸形混合声明均拒绝。命令行原有的拒绝规则不变。
- [353 组对照](scripts/js/pack-claims.cjs)含 102 次预期失败、251 组字节检查。首次新增测试误将已列出的另一个合法摘要当作未授权数据。改为逐一用两边的 ssri 检查，明确断言 24 组合法备选，并对每个有声明的成功组另验第三份未列出内容必须失败。另验 57 项防护。
- [9 条定理](Vnpm/Proofs/ApiPackClaims.lean)覆盖非声明状态、合并成功后的约束、实测算法、两边各自的匹配证据和最终返回的字节。散列函数输出及 JS 到原生调用之间的传递仍属信任边界。

### P11.12d.4d.2d 注册表清单和归档交付

- [清单检查](Vnpm/Api/PackRegistry.lean)复用审计的原始身份检查。将 JS 引用同一个 dist 的全部版本键传给 Lean，要求至少一项且全部等于清单版本。先检查名称和原始 _id，再做[共享规范化](Vnpm/Registry/Manifest.lean)。只接受 dist.tarball 提供的 HTTP(S) 地址。无论元数据是否带签名，都不允许直接使用清单中残留的 _resolved 访问本地文件。
- [库调用](workspaces/pack-registry.cjs)串起获取元数据、选版、对象修改、来源检查、下载、独立验摘要和落盘。未执行归档里的生命周期脚本。显式要求签名或来源证明的调用目前报 ENOTSUP，等待下一步接入。异步操作期间，假设调用方不并发篡改选中的对象或自定义 getter。
- [425 组清单对照](scripts/js/pack-metadata.cjs)覆盖普通、暂存和别名清单、对象引用、字段顺序、依赖去重、命令、脚本和错误。另验 29 项防护及 15 项身份冲突。原版在不要求验证时会接受这些冲突，vnpm 在取归档前拒绝。
- [396 组整链路对照](scripts/js/pack-registry.cjs)含 78 次预期失败、100 次写盘、8 次缓存互读，另验 4 项防护及 7 项差异。原版两次跨范围传递合成密钥头，vnpm 去除。另两次原版在未提供可识别摘要时持久化，三次原版通过合并后的检查而遗漏了一方的独立约束，vnpm 均拒绝交付。HTTP 提供者可能在独立核验前缓存已通过合并校验的数据，后续按摘要读取仍重新检查。
- [8 条定理](Vnpm/Proofs/ApiPackRegistry.lean)覆盖原始身份、冲突版本键、下载地址来源和成功检查的必要条件。引用关系、JS 对象更新、缓存实现与密码库不在这些证明范围内。

### P11.12d.4d.2e 注册表签名验证

- [可信输入](Vnpm/Api/PackTrust.lean)复用审计的密钥选择、发布时间、有效期检查和错误顺序。调用方在对应 registry 的精确主机和路径（包含末尾斜线）上给出公钥。[接口](workspaces/pack-trust.cjs)只导出实际引用的公钥，重复 ID 使用第一项。签名消息绑定包名、版本及公开的摘要字符串。有签名时要求可识别的摘要。
- [执行](Vnpm/Runtime/ApiTrust.lean)调用已有的 Node 公钥验证器。桥接层单独传入自身 process.execPath，验证进程不加载项目模块或继承调用方选项。信任启动器、调用方选择的公钥、Node 公钥解析、密码库和 IPC。verifySignatures 在无签名时兼容上游继续，显式返回未签名状态，不把该包记成已验证。
- [184 组对照](scripts/js/pack-signatures.cjs)用临时 P-256 密钥实签，其中有效签名 90 组、无签名 24 组、失败 70 组。核对身份、密钥作用域、多个签名、过期边界、请求顺序和写盘。另验 24 项防护及 4 个差异。签名存在而缺失摘要时原版跳过签名检查继续取包，vnpm 在下载前报 EINTEGRITY。未访问外部注册表。
- [7 条定理](Vnpm/Proofs/ApiPackTrust.lean)覆盖送验信息、无签名状态、每一项的肯定回答、消息、密钥资格及缺少回答或失败时不能返回已签名。定理不证明外部密码实现。

### P11.12d.4d.2f 注册表来源证明

- [接口](workspaces/pack-trust.cjs)从已选注册表获取证明，使用[送验主体](Vnpm/Api/PackAttest.lean)约束请求路径、精确版本和摘要。[执行器](Vnpm/Runtime/ApiTrust.lean)复用审计流程，要求每条 DSSE 与发布或构建声明匹配，逐项验证公钥、集成时间、PURL 和 SHA-512。未声明证明时沿用原版行为继续，不标记已验证。
- [Sigstore 5](Vnpm/Runtime/Sigstore.lean)使用独立进程和固定依赖。上游 TUF 的强制缓存选项在元数据缺失、损坏或过期时仍可能访问网络。离线调用额外禁用其 fetch，缺失和损坏报告 ENOTCACHED。限制信任目录在 HOME 下，拒绝当前 HOME 子项目内的目录、符号链接和多硬链接文件。仍然信任调用方的公钥、HOME、已建立的本地信任根、所选 Node 与固定 SDK，文件检查未消除并发改名风险。
- [88 组直接对照](scripts/js/pack-attestations.cjs)有 38 组返回已验证的清单、4 组未要求或未声明证明、46 组失败。使用上游 sigstore 与 tuf-js 实际证明、独立签发的临时 TUF 元数据，比较清单字段次序、缓存、请求、错误对象与完整文件。没有声明所指的真实包字节。验证后取包覆盖 404 和错误摘要拒绝，未把替代包记作成功。
- 另有 12 组原版继续、vnpm 拒绝的对照，包括空证明、谓词不一致、缺失摘要、端点越界与显式关闭 TLS 检查。18 组额外防护覆盖坏路径、损坏证明及信任目录。单独核验离线有效缓存、冷缓存与被篡改的目标。全程私有网络，未访问实际签名服务。
- [8 条定理](Vnpm/Proofs/ApiPackAttest.lean)覆盖摘要约束、端点范围、版本绑定、目录限制和实际验证函数对每一条验证结果的要求。密码学、网络和跨进程执行在内核证明之外。

### P11.12d.4e.1a 按固定提交号获取托管 Git 归档

- [Git 计划](Vnpm/Api/PackGit.lean)分别检查清单、第二次读取的来源策略和提交号。[执行](Vnpm/Runtime/ApiGit.lean)与 CLI 共用托管归档解析、子目录、bin、包清单和被动打包，按各自的接口报告错误。[JS 入口](workspaces/pack-git.cjs)仅向已知托管服务发出无凭据 HTTPS 请求，不跟随重定向。重新打包后按调用方和第一次读取的摘要独立验证，第二份核对通过才能写出。
- [141 组对照](scripts/check_api_pack_git.py)覆盖 GitHub、Gist、GitLab、Bitbucket 与 SourceHut，包括 20 组子目录和 36 组来源限制。核对返回 Buffer、日志、全部文件、两次 HTTPS 的路径、头和正文。用私有网络与合成证书，保留原始时间，只替换经时限与校验和检查的时间字段。另有 10 项防护和两组归档替换对照。用窗口内第二次请求返回旧提交，原版用新文件名写出旧包，vnpm 均报 EINTEGRITY，不缓存错误的重打包内容。HTTP 层可能缓存原始提供方响应。
- [7 条证明](Vnpm/Proofs/ApiPackGit.lean)覆盖来源许可、相对路径、二次访问、托管服务、凭据、提交号和不向托管方发送重打包摘要。依赖 HTTPS 提供者对提交号的解释，未从归档重建 Git 哈希。原始 HTTPS SourceHut 写法在跟随解析后要读 Git 对象，单独核对。

### P11.12d.4e.1b 本地 Git 对象与子目录

- [仓库选择](Vnpm/Api/PackGitStore.lean)把二次读取限定在固定提交。元数据响应重新解析地址，检查仓库、子目录、完整提交号及范围。清单中的 `_resolved` 不参与选择。[执行器](Vnpm/Runtime/ApiGit.lean)只读 Git 对象，复用 CLI 子模块限制和被动打包。拒绝仓库路径链接、Git 文件指针、共享对象目录及不安全引用，假定检查后路径未被并发替换。这里的打包尚未执行 Git 准备脚本。
- [隔离对照](scripts/check_api_pack_local.py)中 96 组直接比较包含 43 组失败，另核对 3 组子模块和 4 组正确摘要。覆盖工作树脏文件、未跟踪文件、分支、轻量标签、附注标签、SemVer、短提交号、缓存、许可和 JS 异常的可枚举属性。10 项拒绝检查均未交付文件。额外核对输出包中文件、原始字节、摘要与仓库快照。
- 12 组非固定引用带 `::path:sub` 时，原版初读子包后解析出的地址丢掉目录，实际将根包内容写在子包文件名下。分别用完整提交号的根目录和子目录实测对照，vnpm 始终打出所选子目录。另有 4 组错误摘要，原版警告后仍交付，vnpm 对重打包字节报 `EINTEGRITY`，未写入包文件或内容缓存。
- [7 条证明](Vnpm/Proofs/ApiPackGitStore.lean)覆盖来源、路径、二次访问、有效提交号和元数据对目标的限制。对象、引用和子模块的磁盘读取依赖本机 Git 与文件系统。

### P11.12d.4e.1c 远端 Git 对象与引用变化

- [请求校验](Vnpm/Api/PackGitNetwork.lean)和 [Git 读取](Vnpm/Runtime/GitSource.lean)支持公开 Git、HTTP、HTTPS 仓库。无凭据、无重定向，证书校验不可关闭，支持显式 CA 文件。拒绝离线访问。读取引用后按分支、标签或精确对象选择裸仓库，未公布的引用表达式用镜像。第二次下载可复用发现的引用提示，仍用第一次解析出的完整提交号读对象。只取固定子模块，未检出工作树。
- [远端测试](scripts/check_api_pack_network.py)在三个私有回环服务中直接比较 132 组返回值、日志、文件和传输。Git 守护进程核对启动命令、属性与次数，HTTP(S) 逐次核对路径、请求头及原始 Git 协议正文。额外有 19 项拒绝、凭据与 TLS 测试，6 组保留子目录和 6 组离线边界。原版传递 `offline` 后仍连接远端，vnpm 不连接。
- 在首次读取清单和第二次克隆之间移动 `main` 或 `latest`，三种传输共 6 组。原版按移动后的引用交付内容，仍标注旧提交和原文件名，例如 `sample-2.0.0.tgz` 内为 1.0.0。vnpm 读取原提交。用两份额外的固定提交归档逐字节核对并保留两边原始请求。原对象需在新镜像中仍可读取。
- [9 条证明](Vnpm/Proofs/ApiPackGitNetwork.lean)检查离线约束、来源、目录、提交号、裸仓库参数和提示的作用范围。网络、提交对象内容以及 Git 对广告引用和哈希的解释依赖外部实现。托管平台在未固定分支时的浅克隆和归档失败回退另测。

### P11.12d.4e.1d 托管 Git 的引用发现与克隆深度

- [对象请求](Vnpm/Api/PackGitNetwork.lean)区分是否已有引用列表。除显式 `gitShallow` 外，按上游精确主机名表选择深度。裸仓库可限制为一层，未知的修订表达式保留完整镜像。HTTPS SourceHut 的第二次读取可能是首次 Git 连接，需要先发现引用。
- [147 组跨平台对照](scripts/check_api_git_hosted.py)覆盖五种提供者和 18 种地址拼写，实际比较分支、标签、版本范围、相对修订、指定提交、缓存和写盘。除了完整 HTTP 请求，还单独检查每次 Git fetch 中是否存在深度包。原版使用临时工作树，vnpm 仅取对象。[8 条定理](Vnpm/Proofs/ApiGitDepth.lean)覆盖默认值、显式深度、引用复用和实际命令参数。

### P11.12d.4e.1e 托管归档 HTTP 错误后的 Git 回退

- [回退决策](Vnpm/Api/PackGitFallback.lean)只接受 400 至 599，重新按原始规格、调用位置和来源策略解析，不采信错误响应中的地址。要求已知托管平台、固定提交、无凭据 HTTPS 和有效缓存路径。对象侧禁止递归回到归档接口，验证实际提交号后重打包，第二次交付仍执行字节核对。
- [105 组对照](scripts/check_api_git_hosted.py)包含 401、403、404、410、500 和 503，实测仅第一次、仅第二次和连续两次归档失败，以及先从分支或标签获得提交号再回退。检查每个预定响应均已消耗、原始请求、Git 协议、返回值、日志、完整缓存与输出文件。[8 条证明](Vnpm/Proofs/ApiGitFallback.lean)覆盖 HTTP 状态范围、离线拒绝、HTTPS 来源、提交号和归档正文不变。无真实托管服务或账号访问。

### P11.12d.4e.1f 托管归档格式错误

- [回退分类](Vnpm/Api/PackGitFallback.lean)只在 tar 解析器拒绝首块，且原始响应非空、含非零字节、无 gzip 标识、无有效 tar 首头时允许转 Git。再次校验至多 512 字节的前缀。已经识别的条目、大小限制、路径错误、损坏的 gzip 或解包失败都不会转入这个分支。
- [JS 调用](workspaces/pack-git.cjs)在已检查的缓存临时目录下创建独立的 `git-clone` 工作目录，作为归档子进程的 cwd 与临时文件根。退出时只允许删除空目录。HTTP 时间在流结束时采集，归档诊断按原版顺序发出。[74 组对照](scripts/check_api_git_hosted.py)保留原始输出，逐项校验错误字段、工作目录父级、唯一的六字符随机后缀和清理结果后才归一该后缀。另有 6 项独立拒绝检查。
- [8 条证明](Vnpm/Proofs/ApiGitFormat.lean)覆盖格式分类、已识别头、错误原因与 HTTP/格式回退分支分离。共用 HTTP 报告的四个注册表适配层 TAP 套件分别通过 6、6、5、5 个文件，四项 JS 覆盖率均为 100%。

### P11.12d.4e.2a Git 准备脚本的授权范围

- 在 [CLI 自建仓库](scripts/check_git_prepare.py) 中复现旧版 vnpm 的越界授权。给根包配置 `#path:other`、`#semver:*`、未知片段或“相同 SHA 加其他目录”时，根目录的 `prepare` 都执行了两次。原版同样执行。测试只运行夹具内的标记脚本。
- [脚本来源](Vnpm/Lifecycle/ScriptIdentity.lean)现在以[原始授权片段及实际目录](Vnpm/Lifecycle/GitScope.lean)匹配。范围、不完整或被截断的片段、额外属性和跨目录规则不能授权。完整版本相等或至少 7 位小写十六进制提交前缀可匹配。拒绝规则保留以前的命中，并覆盖新授权。托管地址可能省掉空 `#`，因此从原始请求核对。准备快照按实际选定目录保留提交地址，独立于公开的 `_resolved` 及包声明。
- [10 条证明](Vnpm/Proofs/GitScope.lean)覆盖选中目录相同、原始规则、前缀下限、拒绝保留和解析结果。已有 354 组来源、480 组策略与原版一致。Git 准备 CLI 新增 26 组，共 166 组。一次运行中 70 组直接一致、56 组 JS 退出仍有临时文件而额外等待清理后完全一致、40 组单列授权差异并与原版禁脚本对照。此项不主张验证远端归档一定来自给定提交，或消除历史公开地址丢目录的兼容问题。

### P11.11e 反向核对手写证明清单

- [检查器](scripts/check_proofs.py)补齐同一行带属性的定理和函数。每个有选择位置的内核 theorem 都必须能对应具名证明、结构体投影或派生实例。详见[清单边界](docs/PROOFS.md)。
- 复核发现之前漏记了一个带 `@[inline]` 的私有函数和正在接入的两个带 `@[simp]` 的证明。原有内核与传递公理检查包含这些声明。保留原始匹配和行号校验，无法归类即失败。

### P11.12d.4e.2b 库级 Git 准备过程

- [调度](Vnpm/Api/PackGitPrepare.lean)仅采用调用方显式的布尔授权。沿用实际快照的来源判定、生命周期触发条件及 32 层上限。默认被动打包，已访问来源只跳过安装。自定义安装程序、命令和安装配置不会被执行，若需安装则报告 `ENOTSUP`。嵌套进程固定为相邻的 vnpm，参数约束本地安装、离线选项、包含开发依赖、禁用审计和保存。
- [二进制入口](Vnpm/Runtime/ApiGit.lean)只将已核准快照写入受检查缓存下空的 0700 临时目录。安装与准备阶段保留在[JS 进程层](workspaces/pack-git-prepare.cjs)，前台脚本输出不会混入二进制协议。准备前后重读包和实际文件，仍走目录归档、摘要和交付校验。检查真实目录、设备号与 inode 后才清理，假设单次检查与操作之间没有并发替换。主动授权即信任该包的代码，临时目录不是脚本沙箱。
- [14 条内核证明](Vnpm/Proofs/ApiGitPrepare.lean)涵盖授权来自调用方、严格布尔值、忽略脚本、拒绝与递归、参数和目录形状。[107 组本地测试](scripts/check_api_git_prepare.py)中 63 组成功、安装失败 10 组、准备失败 2 组、独立拒绝授权 24 组、递归与自定义命令拒绝 8 组。原版只用固定导出内的绝对 CLI 路径。对失败的安装子进程先核对两个实际程序与参数，再消去程序名和经验证的唯一临时后缀。独立检查 5 个被动帧、1 个文件准备和 6 个路径拒绝。另回归 96 组本地来源、132 组网络来源、141 组托管包、147 组克隆深度、105 组 HTTP 回退、74 组格式回退、707 组来源与 251 组目录钩子及各自的单列差异。
- 当前 822 个库模块，33,825 条内核声明，2,043 条手写定理，15 项结构体投影与 2 个派生实例单列。内存中对 2 条带属性的定理分别移除记录、破坏行号及名称，共 6 次均被清单拒绝。

### P11.12d.4f.1 libnpmpack 异步开发入口

- [异步 pack](workspaces/libnpmpack/lib/index.js)默认打包当前目录。[请求投影](workspaces/pack-input.cjs)支持字符串、原始值嵌套和带 `name/rawSpec/where` 的对象。类型、来源和下载地址重新交给 [Lean](Vnpm/Api/PackInput.lean) 计算，Git 需再次解析到同一仓库、目录及版本。对象伪造的 `fetchSpec`、`type` 和 `registry` 不能决定执行路径。错误保留 Node 原生路径异常及可枚举字段，不承诺上游内部 Result 类的原型或堆栈相等。
- [10 条定理](Vnpm/Proofs/ApiPackInput.lean)涵盖五类来源、目录钩子范围、解析前提、Git 一致性和来源拒绝。[公开入口差分](scripts/js/pack-entry.cjs)246 组相同，含 37 组失败及 33 组实际写入，另 6 组防护断言。初跑第 25 项 JS Promise 已返回但缓存仍有克隆。复测 36 对 Git 案例在返回时单列临时目录，JS 35 次仍有克隆，vnpm 均清理。两侧都等 Node 完成未决文件操作后要求临时目录为空，并逐项比较完整树。原始日志、HTTP、返回字节及文件树均留存。
- [工作区映射](docs/WORKSPACES.md)已更新。原版单个 TAP 文件和初始六个附加文件的断言通过，JS 覆盖率四项为 82.50%、71.69%、84.09%、82.91%，套件仍失败。下一项在保持阈值和原测的条件下接入完整补充用例。

### P11.12d.4f.2 libnpmpack 原测与补充验证

- [隔离运行器](scripts/api_tap.py)检测原版入口的引用和测试文件摘要。单个原测文件和 11 个附加文件通过，32 个被测 JS 文件的语句、分支、函数、行覆盖率均为 100%。独立复测注册表签名 184 组和来源证明 88 组，另有 16 组策略差异和 42 组防护。Git 准备增加 6 组继承环境差分，共 113 组。
- 默认差分纳入打包库原测。七个库联跑 49 个 TAP 文件通过，均保留原阈值。[运行说明](docs/UPSTREAM.md)记录补充测试的早期失败。覆盖率仅适用于测到的 JS 文件，Lean 另有证明和执行验证。该入口供本地开发，尚未作为独立 npm 包分发。

### P11.12d.5a 补丁分类和比较

- [文件对解码](Vnpm/Api/DiffFormat.lean)复用 [CLI 格式化器](Vnpm/Diff/Format.lean)与已验证的编辑序列回放检查。按 POSIX basename 忽略末尾斜杠，点文件取首点后的整个名称。直接调用 [shouldPrintPatch](workspaces/libnpmdiff/lib/should-print-patch.js) 的 `diffText` 强制输出文本。[formatDiff](workspaces/libnpmdiff/lib/format-diff.js) 与原实现相同，不传这个选项给分类器。
- [10 条定理](Vnpm/Proofs/ApiDiffFormat.lean)涉及二进制判断、区分缺失文件与空文件、逐位置文件对、错误返回、相同文件和仅显示名称。[库差分](scripts/js/diff-format.cjs) 3,431 组一致，其中 1,338 组分类含 262 个原版扩展名、2,066 组格式化及 27 组重复键与调用形状，含 6 组异常。另有 11 组协议和参数防护。接口限字符串内容和文件模式、整数上下文及 64 MiB JSON 帧，保留已有编辑搜索上限。

### P11.12d.5b 归档成员与合并顺序

- [untar](workspaces/libnpmdiff/lib/untar.js)逐个发送原始 tar 或 gzip，返回文件名 Set 和带调用方前缀的 Map。仅在内存比较。[Lean 成员读取](Vnpm/Api/DiffFiles.lean)使用有界解压和 tar 折叠，与 CLI 共享筛选、UTF-8 转换和索引更新。严格拒绝被选中的不安全路径、损坏的 tar 头和解压错误，错误码 `EDIFFUNTAR`。根部单段文件沿用原版空键，成员标签不用于落盘。
- [12 条定理](Vnpm/Proofs/ApiDiffFiles.lean)覆盖成员判定、跳过链接、路径拒绝、首次位置、最近一次内容、其他键不变和失败。重复覆盖按顺序与全部键的观测结果证明。[库差分](scripts/js/diff-untar.cjs)309 组一致，其中保留全部 212 组既有筛选样本、96 组 USTAR/GNU/PAX 及多归档和 1 组空列表。另有 13 组拒绝。输出受 JSON 帧大小限制。

### P11.12d.5c.1 已安装包的归档

- [路径判断](Vnpm/Api/DiffTarball.lean)在解析后识别安装槽，再对实际读取目标进行独立检查。[目录读取](Vnpm/Runtime/DiffInstalled.lean)按层收集目录、文件、包内链接和随包依赖，跳过准备脚本，使用 Linux `stat` 和 `readlink`。假定调用方选定的根和文件系统在读取期间稳定，不保证并发替换安全。目录可通过工作区链接到达。多项随包依赖的实际排序和更复杂的链接图仍待核对。
- [归档写入](Vnpm/Archive/Installed.lean)在返回前解码并检查所有成员的标签、模式、类型、链接目标、内容与字节上限。目录不记时间，文件与链接使用固定时间。只允许前导上行分量且不得超出包目录，归档不解包到磁盘。[12 条定理](Vnpm/Proofs/ApiDiffInstalled.lean)包括路径选择、空清单错误、回读一致性和链接深度。共享读写器回归通过 41 组归档、14 组拒绝、230 组 gzip、66 组完整写入、212 组文件筛选和 2,066 组补丁。
- [库差分](scripts/js/diff-installed.cjs)114 组一致，含 66 组原始 tar、gzip 和补丁，12 组空或缺失目录的 TypeError 及 36 组来源选择。初次空目录对照发现原版报错，已修复并保留全部布局。另有 8 组拒绝和 12 组有意差异。原版会加入 `package/../.bin/p` 或包外目标的符号链接，vnpm 不读取相邻链接、跳过逃逸目标。分别检查唯一的额外链接记录、其他字节及完整补丁，并保留原始归档。整组额外重复十次通过。

### P11.12d.5c.2 读取清单与二次取包

- [来源规则](Vnpm/Api/DiffSource.lean)区分首次清单的根请求与二次取包。两次都执行策略，注册表指向的远程地址有单独例外。[读取实现](workspaces/diff-fetch.cjs)将首次检查记录与清单对象绑定，拒绝伪造、复制或改变地址的普通取包请求。安装槽独立走上一节的只读路径。目录只运行允许的 `prepare`，不运行 `prepack` 或 `postpack`。复用打包库的文件、HTTP、Git、缓存和摘要验证。
- [11 条定理](Vnpm/Proofs/ApiDiffSource.lean)约束清单许可、重解析、绝对路径、远程例外、目录授权和禁写输出包。JS 对象身份、传输和文件系统仍须信任。[库差分](scripts/js/diff-fetch.cjs)139 组一致，含 52 组失败和 26 组脚本，完整核对响应、请求、事件和文件。另有 11 组防护和 6 组差异。原版接受 4 个换包样本，vnpm 报 `EINTEGRITY`。另两项分别阻止跨源转发自定义头和明确拒绝的脚本。允许的目录脚本仍可改变其包内容。
- 共享代码另验打包入口 246、目录 251、文件 339 组。打包库 12 个 TAP 文件通过。证明清点涵盖 834 个模块、34,400 个内核声明、2,098 条手写定理。

### P11.12d.5c.3 双包比较入口

- [开发接口](workspaces/libnpmdiff/lib/index.js)保留两个参数的 `EDIFFARGS` 校验、并行读取清单、两份清单成功后并行取包的次序。两包以一帧交给 [Lean 比较器](Vnpm/Api/DiffCompare.lean)，输入归档合计上限 512 MiB，输出 JSON 上限 64 MiB。分割后独立解压和筛选，按左侧顺序及右侧新增项输出。第一个归档失败即停止，不执行第二次解码。各侧解压受现有归档边界限制。
- [成员索引](Vnpm/Api/DiffFiles.lean)以带证明的累加器遍历成员，保持顺序表无重复且与内容表同键。4 条不变量和 [13 条比较定理](Vnpm/Proofs/ApiDiffCompare.lean)覆盖分割与拼接、长度错误、每个文件恰出现一次、两侧取值、解压错误与补丁调用。证明清点涵盖 836 个模块、34,477 个内核声明和 2,115 条手写定理。
- [公共入口差分](scripts/js/diff-pair.cjs)201 组一致，含 28 组失败与 20 次受控准备脚本。另有 3 组换包差异与 10 个非法输入。记录完整补丁、文件、HTTP、事件与错误。并发时间顺序和混合索引检查见[测试说明](docs/UPSTREAM.md)。

### P11.12d.5d libnpmdiff 原测与 Buffer 身份

- [直接格式化](workspaces/libnpmdiff/lib/format-diff.js)现在还支持原测使用的 Buffer。每对文件用一位区分同一个对象和两个不同对象。Lean [先判断内容身份与模式](Vnpm/Diff/Format.lean)，跳过未变条目，按 `diffNameOnly` 只报名称，二进制文件只写头部。要求解析文本时保留 TypeError。标准 tar 读取路径仍按 UTF-8 解码，使用字符串值比较。
- [证明](Vnpm/Proofs/ApiDiffFormat.lean)区分字符串、对象标识、缺项与失败。新增 4 条定理，更新输入和错误分类。复测 3,431 组既有格式化差分，[Buffer 差分](scripts/js/diff-buffer.cjs)672 组一致，含 234 组 TypeError，另有 4 组协议拒绝。清点 836 个模块、34,500 个内核声明、2,119 条手写定理。
- [库原测运行器](scripts/api_tap.py)同时验证 8 个开发适配器，共 66 个 TAP 文件通过。比较库保留全部 5 个原测试文件并加 12 个补测文件，核验 6 处模块导入、25 份源文件与测试材料摘要。40 个 JS 文件四项覆盖率均为 100%。详见[运行说明](docs/UPSTREAM.md)。剩余库入口包括 libnpmpublish、libnpmexec、config 和 Arborist。

### P11.12d.6a libnpmpublish 撤回接口

- [异步接口](workspaces/libnpmpublish/lib/unpublish.js)在指定 registry 读取可写元数据。按[撤回决策](Vnpm/Api/Withdraw.lean)跳过、删除整包或更新文档。更新前检查归档，删除前再次读取，确认有其他版本且目标已消失，以新修订号请求。仅真实 HTTP 404 表示资源已不存在。失败发生在 PUT 之后时，服务器端改动可能已生效。
- 库入口与 CLI 有不同的调用约定。直接调用无版本、星号和最后一个版本都可能删除整包。缺少版本表且明确指定版本时，须有匹配的包名、顶层版本、latest、无冲突标签与时间记录。缺版本表的原测符合这些条件。CLI 的 `--force` 及空版本表拒绝规则不变。库入口要求普通版本或整包请求，拒绝范围、标签、别名、文件和危险路径。预览不写入，离线不联网。
- [12 条定理](Vnpm/Proofs/ApiWithdraw.lean)覆盖来源、缺省证据、整包删除条件、预览、改写后保留其他版本、归档路径和二次确认。复用 CLI 的标签清理和宽松 SemVer 最新版选择。清点 838 个模块、34,647 个内核声明、2,131 条手写定理。
- [隔离差分](scripts/js/withdraw.cjs)376 组一致，含 4 个步骤各自的 401/403/404/409/429/500/503 与 OTP 处理，另有 31 组差异、21 组防护。核对错误类型与字段、请求体、授权、事件、路径与顺序。仅合成环回服务，未向真实 registry 撤回包。

### P11.12d.6b.1 libnpmpublish 发布与暂存请求

- [发布入口](workspaces/libnpmpublish/lib/publish.js)通过 [Lean 计划与二进制协议](Vnpm/Api/Submission.lean)处理清单、版本和标签，按导出的包规格选择 registry 及凭据。核对完整目标和 HTTP 方法，拒绝重定向。支持 PUT、暂存 POST、OTP 重试、响应流及 stageId。归档在首次等待前复制，压缩前后的请求都使用原始归档计算的 SHA-1、SHA-512 和 Base64。只兼容 Buffer、JSON 清单和已识别的摘要选项。来源证明另行接入，当前拒绝任何要求附带证明的写入。
- 保留上游库显式清单与归档内包名可不相同的约定。上传前与 CLI 共用归档路径检查和唯一清单检查，禁止私有包或包含 packageExtensions 的归档，移除外层 patchedDependencies，不改归档字节。预览、离线、无包名暂存均阻止写请求。成功匹配不代表包名和归档内容一致。
- [10 条定理](Vnpm/Proofs/ApiSubmission.lean)涉及请求范围、摘要算法、非预览条件、访问限制、清单过滤、附件和容量上界。清点 840 个模块、34,747 个内核声明、2,141 条手写定理。摘要值来自受信的摘要后端，证明约束传入值及绑定方式。
- [环回差分](scripts/js/submission.cjs)378 组一致，含 16 组指定版本的 HTTP 冲突、正常与暂存响应、gzip、失败和重试。36 组差异分别检查无效归档、未命名暂存、离线及预览。39 组防护包括恶意序列化、继承字段、无效帧、非 Buffer 及重定向。

### P11.12d.6b.2 调用方提供的 Sigstore 证明

- [主体与附件](Vnpm/Api/PublishProof.lean)用当前归档的 SHA-512 和解析规格的 purl 构造单一主体。先对照文件主体，再用同一份复制的归档重算，检查清单与上传字节。离线或混用两种来源时拒绝。文件以只读、不跟随末尾链接、不阻塞打开，要求普通文件，大小不超过 64 MiB，检查读取字节数和状态变化。没有对并发替换中间路径作保证。
- [验证入口](workspaces/libnpmpublish/lib/provenance.js)向 [固定 SDK](workspaces/sigstore.cjs)交付同一份 JSON 的独立副本。仅在验证成功后提交之前准备的附件，不重新读取文件。[8 条定理](Vnpm/Proofs/ApiPublishProof.lean)检查模式、purl、摘要、主体唯一性、附件保留及 UTF-16 长度。签名、TUF 和文件系统是受信依赖。清点 842 个模块、34,793 个内核声明、2,149 条手写定理。
- [真实 SDK 差分](scripts/js/pub-proof.cjs)104 组、17 组独立防护。固定信任材料，隔离的临时 TUF 仓库只替换下载，3 个 SLSA 签名验证通过，载荷各多一个空格的 3 个都被拒。发布库 valid-bundle 与 invalid-signature-bundle 均因时间戳被拒，不能作为真实验签成功。另以[模拟验证器](scripts/js/pub-files.cjs)比较 192 组含失败传递的上传行为，16 组非法归档、16 组对象写入差异，均不计为真实签名证据。

### P11.12d.6b.3 GitHub Actions 与 GitLab CI 自动声明

- [签名前置条件](Vnpm/Api/PublishBuild.lean)复用 CLI 的厂商选择、SLSA 模板与权限诊断。缺少显式 public 时先按固定作用域查询可见性，只有布尔 true 允许继续。签名前检查真实归档，限制签名端点与参数，签名后逐字节对照 DSSE 载荷与载荷类型，再对照当前包和摘要。普通发布与暂存均支持自定义日志命令与透明日志地址。
- [CI 投影](workspaces/publication-ci.cjs)只把构造声明和识别厂商所需的字段交给 Lean。SIGSTORE_ID_TOKEN 和 Actions 请求地址只交付存在位。签名操作使用受信 SDK，不向它转发 registry 凭据、包体或用户 HTTP 头。[8 条证明](Vnpm/Proofs/ApiPublishBuild.lean)涉及字段来源、4 种令牌排除、2 种敏感值投影、签名条件、主体与载荷一致性。没有证明 SDK 或外部环境可信。清点 844 个模块、34,858 个内核声明、2,157 条手写定理。
- [模拟签名器差分](scripts/js/pub-ci.cjs)308 组，含 204 组 CI 字段与声明生成。36 组差异含非布尔可见性、签名器返回其他载荷或类型。42 组防护包括不可信端点和无效帧。未申请真实身份、签名或发布。

### P11.12d.6c libnpmpublish 模块与原版 TAP

- [私有开发包](workspaces/libnpmpublish/lib/index.js)暴露异步 publish 和 unpublish。[独立运行器](scripts/api_tap.py)只在临时导出中让两个原测试文件加载 vnpm 库，并在 libtap 的独立模块实例中保持日志、SDK 及 provenance 替换。执行 28 次发布模块加载、1 次证明模块加载及 1 次撤回模块加载，核对 16 份文件摘要。原来的临时身份服务、证书服务、透明日志和 registry 模拟均保留。
- 运行 `python3 scripts/api_tap.py libnpmpublish`，2 个原测文件、4 个附加文件通过，16 个受测 JS 文件的语句、分支、函数、行覆盖均为 100%。[补测](scripts/js/tap-libnpmpublish.cjs)含不稳定文件、无效协议回复、端点变更、两类重定向与无透明日志条目。9 库合跑共 72 个文件，均达到原 JS 覆盖要求。数字不表示 Lean 语义覆盖或与 npm 全面等价。

### P11.12d.7a libnpmexec 的命令选择与本地查找

- [命令名](workspaces/libnpmexec/lib/get-bin-from-manifest.js)只投影实际枚举顺序、目标等价类与真假，不序列化目标。与 CLI 共用 [selectBin、localBins](Vnpm/Exec/Command.lean)，同一目标的别名优先使用首项，多目标才检查去掉作用域的包名。[目录查找](Vnpm/Api/ExecLookup.lean)使用 Node 的 Unicode 小写投影检查截止目录，按原拼写由近至远调用 stat，检查根目录自身，无匹配边界时查至文件系统根。仅检查普通文件，不执行内容。
- [9 条定理](Vnpm/Proofs/ApiExecLookup.lean)涉及别名、来源、候选目录、边界与查找次序。清点 846 个模块、34,927 个内核声明、2,166 条手写定理。复验原有 742 组命令数据、718 组 npm exec 和 117 组 npx。
- [627 组库差分](scripts/js/exec-lookup.cjs)比较同步结果、异常、Promise 和每个实际 stat 路径，另有 9 组非法输入、10 组继承字段差异。原版对多个不同目标的 `bin` 可从原型取到 constructor、toString、valueOf、hasOwnProperty 或 __proto__，即使没有对应命令也返回名字。vnpm 仅从显式条目选择，保留这些名称作为自有键的对照。

### P11.12d.7b libnpmexec 严格脚本预检

- [预检入口](workspaces/libnpmexec/lib/strict-allow-scripts-preflight.js)只在必要时等待调用者提供的 buildIdealTree。投影包、入边、链接与解析地址后，[Lean](Vnpm/Api/ExecPolicy.lean)与 CLI 共用脚本来源判定、[排除规则](Vnpm/Lifecycle/Review.lean)、[磁盘检查](Vnpm/Runtime/Review.lean)与单次授权提示。prepare 的列举条件与可信来源分开，明确批准或拒绝均算已审核。无磁盘路径时不从当前目录补读。预检不运行脚本，不改节点。
- [11 条定理](Vnpm/Proofs/ApiExecPolicy.lean)覆盖开关、来源缺失、存储链接、筛选和报告。清点 849 个模块、35,025 个内核声明、2,177 条手写定理。[657 组差分](scripts/js/exec-review.cjs)包括构树次数与错误传播、无入链的孤立项、别名、伪造包名、版本错配、binding.gyp 与锁文件占位符，另有 8 组坏帧。初次将包含工作路径的夹具全文编码成目录名，在长路径触发 ENAMETOOLONG，改为顺序编号，数据未改。
- 11 组差异分别记录。两个旁路开关仅接受布尔真，拒绝把非空字符串、数字、数组或对象当作授权。严格模式在构树后仍缺 inventory 时返回 EINVALIDTREE。先固定自有布尔授权项，不接受构树回调补写的放行项。仍信任调用者提供的图与文件系统视图，此检查本身不保证后续执行时文件未变。

### P11.12d.7c.1 libnpmexec 执行请求与交互

- [计划](Vnpm/Api/ExecRun.lean)调用 CLI 的 invocation，区分调用者的 shell 片段与需按命令名转义的第一个参数，明确缺省 shell 只用于选择转义规则。JS [执行入口](workspaces/libnpmexec/lib/run-script.js)保留原数组的修改时机与引用，PowerShell 改用独立的参数列表。复用 Script.load 读取项目包、覆盖 npx 脚本，在 runPath 调用已有进程适配器。CI 仅投影候选键、CI=false 和 NODE 字段。交互开关与提示语也和 CLI 共用。
- [10 条定理](Vnpm/Proofs/ApiExecRun.lean)覆盖参数去向、POSIX 解码、cmd 拒绝、pwsh、交互与 CI，清点 851 个模块、35,122 个内核声明、2,187 条手写定理。新增的 unsafe 记录为枚举 Change 的编译器生成函数 ctorIdx._impl。
- [564 组差分](scripts/js/exec-run.cjs)以回调记录同步修改、异步结果、项目清单、调用选项、日志、终端提示和异常，另有 10 个坏帧。包括 14 种 shell 字段、Unicode 引号和控制字符。该组未执行这些命令，也不代表实际 Windows 进程验证。

### P11.12d.7c.2 真实执行回调

- [真实子进程差分](scripts/js/exec-live.cjs)用只写受控账本的临时可执行文件，覆盖 127 组正常、非零退出和参数异常，其中 78 组逐字核对含引号、换行、替换语法和空格的文件名、参数、PATH 优先级、工作目录和生命周期环境。缺少清单与不同 runPath 分开测试。另用原 ci-info 交叉核对 178 组环境，包括 CI=false。保留调用者的 scriptShell 原值用于类型检查，选择转义规则时采用其字符串表示。
- 初跑暴露三组清理差异，保留原错误对象、日志、参数和事件数量的独立断言。用文件作工作目录时，原版在同步 ENOTDIR 后只有 input start，vnpm 通过 finally 补全 end。子进程启动时 shell 或目录缺失，原版异步 ENOENT 不触发 exit，两个信号监听器保持注册，下一次失败复用该组监听器。vnpm 处理 error 和 exit，在任一返回路径恢复原有数量。复跑 564 组调用记录、742 组命令数据和 835 组 CLI。

### P11.12d.7d 进程内和跨进程缓存锁

- CLI 和 [库](workspaces/libnpmexec/lib/with-lock.js)共用 [Lease](Vnpm/Exec/Lease.lean) 的严格 60 秒阈值与 100 到 5000 毫秒退避。成功 mkdir 后，Linux 进程以禁止跟随链接的目录描述符维持所有权。按当前租约对象处理定时器，过期回调不可刷新后继锁。设备、inode 与纳秒时间以十进制串无损传递，描述符上更新时间，删除前复查名称。仍依赖文件系统的原子 mkdir，最后一次检查到 rmdir 之间不是原子操作，不能排除并发替换，也不承诺跨机器时钟一致。
- [10 条定理](Vnpm/Proofs/ApiExecLock.lean)涉及过期边界、延迟、精度、不一致或已释放时的拒绝。清点 854 个模块、35,188 个内核声明、2,197 条手写定理。[固定 I/O 依赖](scripts/exec_runtime.py)为 signal-exit、read 和 mute-stream。上游只注入路径接口的模拟文件系统没有描述符保证，只有毫秒时间时按秒四舍五入，清理已消失路径按幂等处理。单独运行原 with-lock.js，初次 3 项清理失败，修复后原 14 项通过。未改动测试。
- [28 组直接差分](scripts/js/exec-lock.cjs)覆盖回调、过期、并发、真实刷新和子进程退出，修正首次 mkdir 的相对错误路径，另有 82 组保护与 6 组失锁对照。原实现会在心跳发现替换或改时后删除同名目录，甚至在下一次心跳前返回成功或透传回调异常。vnpm 发现替换后保留该目录并报 ECOMPROMISED。定时器发现失锁会发出 abort，不能强制停止不检查信号的回调。

### P11.12d.7e.1 已安装包选择

- 将 [CLI](Vnpm/Exec/Command.lean) 和[库](Vnpm/Api/ExecMatch.lean)的名称、版本、来源匹配统一到 PackageView。普通包优先检查已安装项，标签或缓存中的裸包名核对来源；目录只在缓存树命中，拒绝两个缺失的解析地址相等就算匹配。按 inventory.query 的结果顺序选择首项，普通全局查找只接纳顶层包。与资助信息接口共享 Actual 加载流程，供[执行库](workspaces/exec-actual.cjs)的投影不开放项目扩展宿主。
- [11 条定理](Vnpm/Proofs/ApiExecMatch.lean)包括任意树在相同清单下的 CLI 与库未命中等价性、首项顺序、目录规则和缓存版本。清点 856 个模块、35,254 个内核声明、2,208 条手写定理。
- [210 组直接差分](scripts/js/exec-actual.cjs)覆盖 npm-package-arg、真实 Arborist 树、180 个节点及 18 个预期错误，另 9 组保护。按位置核对所有节点，逐个名字核对查询顺序。修正匿名项目的空包名及文件系统错误字段次序后重复 10 轮均通过。再验 218 组资助信息读取、742 组选择数据及 835 组 CLI。

### P11.12d.7e.2 命令查找顺序

- [运行库的发现流程](workspaces/exec-discover.cjs)由调用者接入清单、树、安装和启动接口，先处理无参数模式以及显式包列表，再依次检查本地包的自有 bin、本地和全局可执行文件、树与远程清单、译名后的全局命令。与 CLI 共用 [search](Vnpm/Exec/Command.lean)，保留修改参数和 pkgPath 的时机。[8 条定理](Vnpm/Proofs/ApiExecSearch.lean)涵盖空请求、直接查找前提和选择优先级，清点 858 个模块、35,320 个内核声明、2,216 条手写定理。
- [446 组发现差分](scripts/js/exec-discover.cjs)直接调用原库，以受控依赖对照执行顺序、选项、命令、错误、日志和副作用，不在这组用例执行脚本或安装。另有 10 组保护和 6 组差异。原版跨调用仅用 raw 键缓存清单，两次切换模拟 registry 后仍使用首个命令 alpha，vnpm 在单次调用内共享、第二次命中 beta。另拒绝以原型继承项充当项目命令，或以两个空的解析地址推定同源。复验 742 组命令数据和 835 组 CLI。

### P11.12d.7e.3 临时安装的确认和缓存更新

- [缓存路径和安装来源](Vnpm/Api/ExecCache.lean)分别检查调用者传来的排序确为原输入的排列、注册表目标和版本吻合、其他来源与规范请求一致。拒绝换行分隔歧义、根目录和祖先符号链接。CLI 与库共用 [安装确认](Vnpm/Exec/Cache.lean)和清单更新语义，只有布尔真直接授权安装。[12 条定理](Vnpm/Proofs/ApiExecCache.lean)覆盖排序、来源、确认、警告、取消和输入响应。清点 861 个模块、35,418 个内核声明、2,228 条手写定理。
- [安装编排](workspaces/exec-install.cjs)将读取、确认、脚本预审、重建和记录 _npx 放在同一缓存锁内，避免原版两次分段加锁与最终未加锁写入间的竞争。每步检查是否失锁，单次文件系统操作仍无事务保证。[126 组差分](scripts/js/exec-cache.cjs)在真实文件系统上替换调用方安装、提示和预审接口，另含 18 组保护和 6 组差异。拒绝伪造包身份或用非布尔真授权。复验 383 组文档更新、742 组命令数据和 835 组 CLI。此步尚未接入真实依赖安装。

### P11.12d.7f.1 执行前的真实清单

- [清单读取](workspaces/exec-manifest.cjs)复用 diff 与 pack 的首次检查。只重放原始请求和工作路径，忽略调用方附加的来源种类、地址与其他派生字段。Git 对象读取补充经规范化的 bin 与 _id，供命令选择与错误处理使用。[2 条定理](Vnpm/Proofs/ApiPackGitStore.lean)检查来源与允许字段，禁止包替换传输结果、完整性声明或 Git 引用。清点 861 个模块、35,422 个内核声明、2,230 条手写定理。
- [157 组直接差分](scripts/js/exec-manifest.cjs)含 57 组错误，覆盖路径与目录探测、文件、下载、Git、作用域与别名，包含签名和证明开关下的身份拒绝。另有 4 组保护和 21 组差异。原版 pacote 默认接受名字、_id、版本键错位的清单，甚至会改选命令；vnpm 在命令选择前报 EMANIFESTMISMATCH。复验 diff 读取 139、本地 Git 96 与远程 Git 132 组直接比较及各自的额外检查。

### P11.12d.7f.2 只读传输接口

- [HTTP 客户端](Vnpm/Runtime/Http.lean)新增可选读取回调，仍由同一个 dispatch 决定离线拒绝与缓存命中，已指定回调时禁止直接连接或变更请求。分离需要匿名访问的请求。现有 CLI 保留原后端。
- [传输协议](Vnpm/Api/Broker.lean)只准 GET 的元数据和归档头，不传凭据。原始 URL 必须等于规范值，仅在同源且处于原路径内才标记可继承调用方选项。回复检查序号、状态、头与地址。[9 条定理](Vnpm/Proofs/ApiBroker.lean)覆盖授权范围、头与目标、过期拒绝、错误分离、成功结果字节一致。清点 863 个模块、35,546 个内核声明、2,239 条手写定理。
- [运行检查](Tests/Api.lean)覆盖无网络回调的缓存读取与拒绝、回调访问与禁止直接 POST、匿名与非规范来源、伪造头及错误正文。沿用原版 HTTP 对照，复验 258 个缓存读取步骤、106 组写请求及 12 项策略结果。本步尚未从进程通道调用回调。

### P11.12d.7f.3 通过调用方传输求解依赖

- [Node 会话](workspaces/channel.cjs)通过独立的 Unix 流套接字与 [Lean](Vnpm/Runtime/ApiChannel.lean) 对话。新 [3 个原生函数](native/api-channel.c)仅链接开发版 vnpm-api，信任系统提供的已连接本地套接字、读写及 FD_CLOEXEC。应用协议由 Lean 处理，每次只允许一个在途请求，传输帧出错后终止。标准流不能提交传输请求。JSON 64 MiB、二进制 512 MiB，元数据请求回复另限 64 MiB。
- [求解入口](Vnpm/Runtime/ApiExecJob.lean)核对缓存键与路径，禁止继承全局安装、覆盖扩展宿主和写入审计。复用 TreeResolve.prepare 与 Reify.resolve，在求解器处保留错误码，并复核脚本授权。现阶段请求 audit 提交或直接远程 Git 报 ENOTSUP。[Node 读取层](workspaces/exec-transport.cjs)只接收必要字段，由调用进程选择授权，复用原来的跳转与离线检查，缓存写入和内容检查归 Lean。HTTP 响应及运行环境属于信任边界。[12 条定理](Vnpm/Proofs/ApiExecJob.lean)覆盖缓存限制、授权、预审、路径不变与链接排序的排列性质。清点 867 个模块、35,696 个内核声明、2,251 条手写定理。核对 7 个 C 文件的 16 个原生声明。
- [34 组通道检查](scripts/js/exec-channel.cjs)覆盖断流、大小、越序、重复结束、字节分片等。[91 组目标树差分](scripts/js/exec-solve.cjs)含 175 个节点、8 组错误，比较目标位置、命令所用清单字段、错误码、全部请求和缓存树，另 12 组安全检查。保留两边的原始事件，不主张内部日志和完整异常对象相同。复验 126 组缓存编排、140 组注册表传输及额外保护。修正标签两次请求的夹具、ETARGET 等错误丢码、节点顺序和目录来源。此步仅开放开发会话的 exec.ideal，实际安装另验。

### P11.12d.7f.4 缓存清单的脚本权限

- 隔离的原版 npm 和早期 vnpm 都会执行已有 npx 缓存根清单中的 predependencies、dependencies 和 postdependencies。若清单自行声明工作区，脚本还可按项目工作区获得授权。即使开启严格模式也能复现，两种探针只在临时目录写入合成标记。
- [生命周期访问策略](Vnpm/Lifecycle/Reify.lean)区分项目和一次性缓存。[实际安装入口](Vnpm/Runtime/ExecuteInstall.lean)不再为缓存运行项目根钩子，[构建队列](Vnpm/Lifecycle/Build.lean)要求缓存工作区和普通依赖一样取得授权。显式全放行可授权工作区，缓存根仍无项目身份。普通项目原有行为不变。[4 条定理](Vnpm/Proofs/ScriptReify.lean)约束上述入口和队列，新增 [32 组双入口检查](scripts/check_exec_owners.py)逐项断言原版标记和 vnpm 的预期差异、其他文件、权限、输出、严格拒绝后清单及回滚。
- 复验了 1,008 组依赖脚本、7 组链接回滚差异、180 组脚本 HTTP、79 组归档、24 组元数据、304 组注册表、742 组命令数据、718 组 npm exec 和 117 组 npx。

### P11.12d.7f.5 从目标树到缓存安装

- [会话执行器](Vnpm/Runtime/ApiExecJob.lean)识别 exec.reify，复用真实的求解、预审、解包、链接、构建与元数据提交。记录错误的来源，优先报告求解、策略和脚本失败，保留脚本的退出状态与输出。归档请求按完整后缀还原作用域，再按来源和路径选取 [传输权限](Vnpm/Api/Broker.lean)。修正初测中返回根节点少 dependencies、作用域归档丢失合规凭据的问题。
- 注册表未声明脚本和 hasInstallScript 而归档本身明确标记 hasInstallScript 时，原来严格安装会接受归档而不运行脚本。新增[解包后复审](Vnpm/Runtime/InstallTree.lean)检查归档标记对应的未授权脚本，能拒绝安装，不能增加执行队列。注册表与归档均未标记且不会参与构建的隐藏脚本仍保持不运行，安装行为和原版相同。linked 布局的根代理也不享有项目身份。新增 12 条定理检查方法、错误顺序、来源、身份和根代理，清点 867 个模块、35,801 个内核声明和 2,267 条手写定理。
- [132 组实际安装差分](scripts/js/exec-reify.cjs)含 250 个节点与 9 组错误，比较命令所用节点字段、请求、输出错误码、安装及缓存树。另有 15 组保护检查和 1 组同路径重建差异，见[上游记录](docs/UPSTREAM.md)。本地包缓存以绝对和相对来源分开校验，先核对摘要、字节及时间范围再折叠写入时间。链接的间接目标由夹具明确指定并检查最终物理路径。没有宣称两边内部事件流和完整错误对象相同。

- 已复测 304 组注册表执行差分，包含原来误拒的第 294 例。另复测 91 组目标树、210 组实际树、34 组会话保护、32 组权限和 P11.12d.7f.4 所列 CLI 用例。

### P11.12d.7g.1 异步库调用的有界帧会话

- [调用器](workspaces/calls.cjs)按调用创建和关闭独立子进程。仅在当前异步上下文内串行使用，嵌套和并发调用有各自的连接。普通错误消耗一个序号，传输错误终止，关闭需要匹配确认和 EOF。继续使用专用套接字，拒绝意外标准流。同步方法、归档和交互式安装仍使用独立传输。[协议](Vnpm/Api/Calls.lean)限制每个方向的完整 JSON 帧为 64 MiB，单会话至多 2 的 64 次方帧。新增[四条定理](Vnpm/Proofs/ApiCalls.lean)，全库 869 个模块、35,860 个内核声明、2,271 条手写定理。
- [26 组检查](scripts/js/exec-calls.cjs)包括 168 次与单次传输的结果对照、上下文隔离、嵌套调用、序列化失败与参数变更、逐字节读取、关闭和拒绝畸形协议。原有库默认仍为一次一进程，新会话由 exec 接入。

### P11.12d.7g.2 公开的 libnpmexec 开发入口

- [库函数](workspaces/libnpmexec/lib/index.js)接入清单选择、交互、实际树、缓存安装、执行器与隔离的异步会话。内部 [ExecArborist](workspaces/exec-arborist.cjs)实现本库所需的实际树和安装能力，显式注入的 Arborist 仍保留自己的预审与 reify 调用。测试用的依赖替换只存在于隔离的 TAP 驱动。只在开发构建内提供，尚无完整 @npmcli/arborist 对象接口。
- 锁归属覆盖读取、批准、安装、保存，检查每次安装传输前后和最终写清单前的目录与锁身份。对完全相同的观测对和活跃标志可复用纯 Lean 的判定，每次均重新读取文件状态。仅在持锁期间注册进程退出清理，避免新加载的库反复留下监听器。恢复机制不保证跨进程原子性，也不能阻止已开始的外部命令。
- [62 组真实入口对照](scripts/js/exec-entry.cjs)含 10 组错误，用本地服务、受控程序和真实进程检查请求、返回值、参数变更、输入事件、文件及缓存。另断言 2 组安装中换锁、1 组缓存符号链接及 1 组严格预审的拒绝。复测 26 组会话保护、132 组安装、126 组缓存编排、28 组锁、446 组命令发现和各自的保护及差异。

### P11.12d.7g.3 执行库原测与覆盖率

- [原测加载检查](scripts/js/exec-tap.cjs)配合 [TAP 运行器](scripts/api_tap.py)验证 9 个上游文件与 16 个补测文件。核验 98 次目标加载，阻止原版执行库被误用。57 个实际受测的 JS 文件四项覆盖率均为 100%。保留上游 1 项 Windows 跳过。补测包括通道断开、锁目录替换、缓存与来源失败、树查询、输入回调、传输错误和脚本预检。详见[原测记录](docs/UPSTREAM.md)。
- 联合运行现有 10 个开发库，累计 30 个上游 TAP 文件和 67 个补测文件通过。四项覆盖率仅针对各套件装载的 JS 文件。Lean 的证明范围和原版库自身的测试结果单独记录。

### P11.12d.8a.1 配置库插值与脚本列表

- CLI 和[配置库](workspaces/config/lib/env-replace.js)共用[插值分段](Vnpm/Config/Input.lean)。JS 保留环境对象及读取顺序，只向 [Lean 接口](Vnpm/Api/ConfigText.lean)传待展开文本。替换结果不递归解析。脚本列表复用命令行的分割、Unicode 去空白及过滤逻辑，保留重复项。
- [9 条定理](Vnpm/Proofs/ApiConfigText.lean)含字符串环境下每段和完整返回计划与 CLI 展开相同，奇偶反斜杠、缺省值、列表成员、拼接与拒绝协议错误。计划解释的证明不涉及 JS getter、符号和类型转换。[对照](scripts/js/config-text.cjs)覆盖这部分可观察行为，共 700 组直接比较和 10 组协议拒绝。适配字符串及 String 包装对象，未实现自定义 replace 方法。

### P2 补充与 P11.12d.8a.2 权限掩码

- [文本规则](Vnpm/Config/Umask.lean)区分十进制、前导零和 0o 八进制。原本从环境读取 08 会错误回退为十进制 8，单独的 0 也丢失警告。现在语法失败保留原字符串，数字在校验阶段检查 9 个权限位。[8 条定理](Vnpm/Proofs/Umask.lean)覆盖合法数字、进制选择、不回退、末位与数值范围。
- [208 组命令](scripts/check_config.py)覆盖命令行、环境、用户文件、项目文件与变量插值。命令行先校验文本，允许 777。文件和环境先转换再校验数字，777 触发警告。初次手工运行将 vnpm 指向本地构建目录，104 个完整 JSON 只相差 node-gyp 绝对路径。按默认流程共用独立导出目录后 208 组、原有读取 353 组和校验 191 组逐字节通过。

### P11.12d.8a.3 配置类型与校验

- [开发依赖](scripts/config_runtime.py)在固定导出中提取 nopt、abbrev、ini、proc-log、ci-info，离线核验 5 个包的目录摘要。只使用私有 nopt 实例。JS 负责保留构造器与路径模块的对象身份、属性写入、非有限数和 parseInt 舍入。[Lean](Vnpm/Api/ConfigType.lean)选择权限掩码进制与数字、检查范围、执行 SemVer 校验与格式化，提供扩展类型描述。
- [8 条定理](Vnpm/Proofs/ApiConfigType.lean)联系返回计划与两种进制的语法、数值范围和版本解析成败。[274 组对照](scripts/js/config-types.cjs)含类型对象、描述、路径、掩码的字符串与数字、精度和异常，另有 12 组协议拒绝。SemVer 校验接受字符串，不复用外部 semver 包的实例。JS 的路径解析和数值转换仍属信任边界。

### P11.12d.8a.4 配置字段转换

- [字段入口](workspaces/config/lib/parse-field.js)将自定义定义投影成构造器存在性。由 [Lean](Vnpm/Api/ConfigField.lean)决定去空白、双换行列表与布尔值、null、undefined 的顺序，再展开表达式，选择日期、路径、权限掩码和数字转换。[JS 边界](workspaces/config-field.cjs)保留对象与稀疏数组、getter 的时序、主机 Date 与 path.resolve 语义。
- [9 条定理](Vnpm/Proofs/ApiConfigField.lean)覆盖上述优先级、保留文本的条件、缺值和批次拒绝。[差分](scripts/js/config-field.cjs)对照 20 类定义组合，966 组直接比较，17 组协议错误。Windows 平台参数只验证主机路径模块下的波浪号规则。

### P11.12d.8b.1 配置对象与七层存储

- [配置对象](workspaces/config/lib/index.js)按 [Lean 表](Vnpm/Api/ConfigStore.lean)建立七层原型链。各层自有键的七个存在位决定来源，显式 undefined 也会遮住低位。原始对象只在三种文件层跟随改写。[JS 存储](workspaces/config-store.cjs)保留引用与访问器、有效性、合并回调、缓存身份及失效顺序。
- [12 条定理](Vnpm/Proofs/ApiConfigStore.lean)覆盖来源与 CLI 的一致性、位编码和表长、前置层不含该键、可写位置、保存模式、校验和加载顺序。首次清单检查拒绝未分类的局部 LawfulBEq 实例，现将同一证明命名为定理再注册局部实例。
- [217 组直接比较](scripts/js/config-store.cjs)含所有 128 种存在位与逐层删除、脏标记、合并缓存、原始对象、访问器和加载前错误，另有 4 组协议拒绝。用相同的派生类覆写 loaded 访问器隔离存储操作。此处未验证 load 与文件系统。

### P11.12d.8b.2 配置警告与诊断

- [诊断规则](Vnpm/Api/ConfigNotice.lean)识别受支持的键与作用域后缀、单横线多字符选项及类型建议。复用 [Argv](Vnpm/CLI/Argv.lean) 的参数提示。未知项按来源查询，默认排除 env 和 publishConfig。JS 保留队列、位置参数和调用者传入的对象引用。
- [8 条证明](Vnpm/Proofs/ApiConfigNotice.lean)覆盖识别、警告来源、保留记录、参数次序和拒绝路径。[418 组对照](scripts/js/config-notice.cjs)检查重复项、移除和再次输出、无效类型的两次日志与有效性、错误对象和查询身份。另验 10 组错误协议。

### P11.12d.8b.3 默认值、参数、环境与单层加载

- [加载器](workspaces/config-load.cjs)实现默认值、前缀与主目录、命令行、环境以及内置、用户和全局文件的独立入口。保留原文对象、读取错误、动态 globalconfig 和 global-ignore-file 访问器。私有 nopt 与 ini 只在 JS 库中使用。纯转换计划按层批处理，环境替换与实际写入逐键完成。选择环境键只需键名及空值标记，选项检查只需匹配的短名；转换时原始配置字符串会通过进程内的私有管道传给本地子进程。
- [Lean 规则](Vnpm/Api/ConfigLoad.lean)决定冲突抛错、环境项被显式命令行项压制、前缀与重复来源诊断。[9 条证明](Vnpm/Proofs/ApiConfigLoad.lean)覆盖拒绝与优先级。[187 组比较](scripts/js/config-load.cjs)逐步观察成功及失败时各层、来源、原文、不可用文件、参数、未识别键和日志。另验 10 组协议错误。尚未走完完整的 load。

### P11.12d.8b.4 项目、工作区与目录发现

- [目录发现](Vnpm/Runtime/ApiConfigRoot.lean)沿祖先查找 package.json 或 node_modules，复用 CLI 的 [workspaceMapWith](Vnpm/Runtime/Workspaces.lean) 检查所有匹配包及重复名称。[库入口](workspaces/config-project.cjs)保留先发现的目录和清单状态，再报告父工作区错误。损坏清单用带文件身份检查的读取器复现，若错误不能复现就拒绝。全局模式或项目和用户配置同名时登记忽略原因。
- [8 条证明](Vnpm/Proofs/ApiConfigRoot.lean)涵盖停止点、最近目录与 CLI 的一致性、已有前缀、候选目录、提升与项目文件。242 组[直接比较](scripts/js/config-project.cjs)覆盖重复加载、链接、否定模式、冲突和无效清单中的异常、部分状态和日志，另有 10 组协议错误。目录深度、模式语法与 symlink 遍历仍受原有工作区模型限制。

### P11.12d.8b.5 完整加载与环境导出

- [公开 load](workspaces/config/lib/index.js)按 Lean 加载表区分同步调用与异步文件步骤，成功后先标记已加载，更新前缀，按选项导出环境。重复加载明确拒绝。[JS 导出](workspaces/config/lib/set-envs.js)保留构造器身份、数组元素浅比较与写入顺序。导出接口只给 [Lean](Vnpm/Api/ConfigExport.lean)键名。四个布尔量决定是否恢复默认或覆盖环境，同 CLI 共用私有键排除和命名规则。
- [8 条证明](Vnpm/Proofs/ApiConfigExport.lean)涵盖决策表、键过滤及响应对齐。抽出 publicKey 后原有 excluded 证明需展开该定义，原命题不变。补充的夹具初次与隔离环境已有的 project 同名，改用独立子目录。[755 组直接比较](scripts/js/config-env.cjs)含 677 组独立导出、78 组实际 load 的成功和失败路径，另有 5 组协议拒绝。

### P11.12d.8c.1 目录作用域和凭据对象

- [JS URL 适配器](workspaces/config/lib/nerf-dart.js)按主机和路径目录定位作用域。[Lean](Vnpm/Api/ConfigCredential.lean)按字段存在性决定写入和删除顺序、令牌优先级、清除范围和错误。读写计划不接收凭据值。[适配器](workspaces/config-credential.cjs)按计划就地调用 get、set、delete，保留 Buffer 行为。与原版一样，先删除 always-auth，证书对可能在用户名密码不全导致抛错前写入。
- [10 条定理](Vnpm/Proofs/ApiConfigCredential.lean)覆盖成对写入、选择规则、清除范围和保留邮箱。[290 组对照](scripts/js/config-credential.cjs)含标准 URL、两种注册表路径与五字段组合、七字段读取的全部 128 种组合、调用记录、原始数据和错误状态。另验 7 组协议拒绝。只使用合成数据。

### P11.12d.8c.2 有效性与认证字段修复

- [共享规则](Vnpm/Config/Auth.lean)按固定顺序处置废弃键、用户名密码、邮箱和证书对。[校验接口](Vnpm/Api/ConfigAuth.lean)只接收字段及配对关系的存在标记、位置和作用域。[JS 对象层](workspaces/config-validation.cjs)保留 nopt 对每层的清理、对象有效性、ErrInvalidAuth 属性与问题次序，按当前位置避免覆盖已有目标，优先迁移原始表达式。
- [10 条定理](Vnpm/Proofs/ApiConfigAuth.lean)含删除与迁移条件、已占位置、原文回退和无效输入。[596 组对照](scripts/js/config-validate.cjs)含 9 个认证项的全部 512 种存在组合、自动或指定列表修复、跨层冲突、损坏数据、占位符和动作后再次校验。另验 7 组协议拒绝。

### P11.12d.8c.3 配置文件保存

- [Lean 决策](Vnpm/Api/ConfigSave.lean)按初始记录、目标类型、版本一致性和序列化结果选择跳过、新建、覆盖、删除或拒绝。[Linux 适配器](workspaces/config-save.cjs)使用私有版本记录、逐级不跟随链接的目录描述符、新文件独占打开和写前字节对比。用户文件最终模式 0600，项目与全局文件 0666。更新原地写入，未证明并发替换、断电或 I/O 异常下的原子性。读取、时钟精度、文件系统和 ini 编码仍在信任边界。
- [9 条定理](Vnpm/Proofs/ApiConfigSave.lean)覆盖六类结果的充要条件和协议分支。[103 组对照](scripts/js/config-save.cjs)含 90 组六次连续保存，另测 20 组保护与 2 组有意差异。原库在全局模式和用户配置与项目配置重合时会把忽略原因当作相对路径，向进程当前目录写出名为 `(global mode enabled, ignored)` 或 `(same as "user" config, ignored)` 的文件。vnpm 对这两种来源均返回 EUNSAFEFILE。只在独立临时目录复现。

### P11.12d.8d.1 自定义配置定义和用法

- [Definition](workspaces/config/lib/definitions/definition.js)保留构造器、字段顺序、原型与类型对象身份。[Lean](Vnpm/Api/ConfigDefinition.lean)校验必需字段、未知字段和键，生成类型、提示、短选项、正负开关、枚举、重复参数等描述。JS 边界负责构造器识别与对象转字符串，固定表另有批量入口。
- [9 条定理](Vnpm/Proofs/ApiConfigDefinition.lean)含校验成功的充要条件、缺失优先级和多类型参数规则。[148 组对照](scripts/js/config-definition.cjs)含 20 批各 32 个定义和 64 组独立构造，另有 8 组协议拒绝。帮助段落和内置项见后续步骤。

### P11.12d.8d.2 帮助文本

- [排版器](Vnpm/Api/ConfigHelp.lean)按 UTF-16 码元计宽，处理段落、缩进、列表、代码围栏、互斥与废弃提示。[9 条定理](Vnpm/Proofs/ApiConfigHelp.lean)覆盖宽度边界、换行条件和围栏内部段落的逐字保留。
- [240 组对照](scripts/js/config-help.cjs)逐字比较 15 种终端宽度与 16 种输入，另有 3 组无效请求。初次手写的 Lean 例子误把独占一段的三个反引号视为持续打开的围栏。按上游规则该段也以围栏结尾，下一段会换行。现同时对照裸围栏与带语言名的围栏并分别验证。

### P11.12d.8d.3 内置项数据与默认值

- [元数据提取](scripts/config_catalog.py)在固定导出中截取构造参数，只保留[声明数据](workspaces/config/catalog.json)，记录 npm 12.2.3 和许可证路径，默认差分逐字校验。191 个键中 102 个共享键名转换、53 个有独立转换、36 个不转换。初次数错的手工统计由函数身份清点纠正。此步只分类，转换规则另行实现。
- [CLI 与库](Vnpm/Config/Defaults.lean)共用五类环境默认值。[Lean](Vnpm/Api/ConfigCatalog.lean)使用既有默认表、短选项与认证字段表，附加平台、CI、TTY 规则。[JS](workspaces/config-catalog.cjs)绑定类型身份、本地网卡、已验证的私有 node-gyp 路径和独立可变数组。
- [10 条定理](Vnpm/Proofs/ApiConfigCatalog.lean)及[96 组对照](scripts/js/config-catalog.cjs)覆盖全部默认值、六套环境与四个布尔量的组合，另核对完整元数据、短选项及 3 组协议拒绝。路径根不同的 node-gyp 保留原记录，检查精确相对路径与文件字节。Windows 仅模拟平台字段。

### P11.12d.8d.4 基础转换与网络参数

- [Lean](Vnpm/Api/ConfigProjection.lean)确定普通键名、注册表作用域透传和 28 个特殊目标，解析证书分段、发布时间排除项和终端条件。[JS 转换](workspaces/config-projection.cjs)以原对象执行属性访问、路径拼接、读文件、时钟、数值强转、querystring 和容器写入。普通参数值和注册表凭据无需送入 Lean。
- [10 条定理](Vnpm/Proofs/ApiConfigProjection.lean)覆盖连字符、键长、作用域、证书来源、去空与终端。对照入口[541 组](scripts/js/config-projection.cjs)含共享的 102 个键、注册表选择、读写次序、对象身份和失败，另有 4 组无效协议。测试代理只记录被测调用中的访问，避免序列化报告时读取属性带来的额外事件。

### P11.12d.8d.5 依赖选择和可变配置

- [Lean](Vnpm/Api/ConfigSelection.lean)按原读取顺序生成 saveType 变更表、互补类型、依赖条件组、别名和安装策略。[JS 适配器](workspaces/config-selection.cjs)在原对象按顺序读写，保留 Set 身份语义、推入旧数组的副作用、NODE_ENV、动态函数引用、工作位置和锁选项联动。
- [10 条定理](Vnpm/Proofs/ApiConfigSelection.lean)覆盖标签唯一性、判定表与稳定输入的一致性、清除条件、peerOptional 的组合拆分和幂等性。[877 组对照](scripts/js/config-selection.cjs)覆盖另外 22 个转换、512 组依赖条件和共享或冻结数组、读值会改变的访问器，另测 3 组协议错误。

### P11.12d.8d.6 用户代理和工作区关联

- [CLI](Vnpm/Lifecycle/Environment.lean)与[库](Vnpm/Api/ConfigAgent.lean)按相同顺序处理大小写不敏感的六类占位符、首尾 JS 空白和[CI 主机](Vnpm/Config/CI.lean)。[适配器](workspaces/config-agent.cjs)复用真实 URL、进程与 ci-info，对 JS 函数、含美元扩展的替换串和自定义对象保留原生替换语义，写回环境变量。此步覆盖剩余 3 个独立转换。
- [10 条定理](Vnpm/Proofs/ApiConfigAgent.lean)覆盖占位符识别、主机后缀和两条执行路径。[294 组对照](scripts/js/config-agent.cjs)含 GitHub Actions、其他 CI、工作区、嵌套替换、回调和错误，另有 3 组协议拒绝。复测[版本生命周期](scripts/check_lifecycle.py)全部 79 组 CLI，新增 4 组代理字符串。

### P11.12d.8e.1 认证错误类型

- [公开错误类](workspaces/config/lib/errors.js)与 validate 共用原问题数组，保留原型和可枚举字段。[消息入口](Vnpm/Api/ConfigAuthError.lean)复用 CLI 诊断。[5 条定理](Vnpm/Proofs/ApiConfigAuthError.lean)含全部成功校验出非空问题的列表与错误消息一致性，前提为 JS 按原访问顺序投影问题字段。
- [116 组对照](scripts/js/config-errors.cjs)含空数组、稀疏数组、未知动作、类型转换与异常，另 4 组协议拒绝。[校验入口](scripts/js/config-validate.cjs)增加 instanceof，596 组直接与 7 组拒绝均通过。

### P11.12d.8e.2 配置库入口

- [私有工作区](workspaces/config/package.json)导出 Config 及 13 个原子路径对应的 JS 文件。[组合入口](workspaces/config-definitions.cjs)按定义表连接 155 个转换键与 54 个函数身份，保留同一输出对象、可变定义和动态属性读取，未分类的特殊转换直接报错。
- [55 组集成对照](scripts/js/config-integrated.cjs)逐字比较全部 describe() 结果、函数名字与共享关系、40 组叠加、继承与回调，以及 12 组全定义 load、校验和缓存更新。初查修正 6 个箭头函数名字为空的问题。裸转换能产生 peerOptional，加载器按互斥规则拒绝同时传入 --save-peer 与 --save-optional，另有两个各自成功的输入。原有 877 和 294 组亦复测通过。

### P11.12d.8e.3 配置库 TAP 与联合验证

- [入口](scripts/api_tap.py)保留原版 11 个文件、快照、断言、超时与覆盖率，增加 6 个文件。独立记录原版加载次序后，验证 [195 次模块载入](scripts/js/config-tap.cjs)及 22 个源码与夹具摘要。17 个文件通过，JS 适配层语句、分支、函数和行均为 100%。[上游地图](docs/UPSTREAM.md)列出路径、依赖和初次失败。
- 19 个[配置库差分入口](scripts/check_api_config.py)共 7,115 组直接对照、140 组保护与 2 组独立差异。11 库联合 TAP 通过 114 个文件（41 个上游与 73 个补充），保留 1 项 Windows 条件跳过。Linux 私有开发库，未承诺任意 JS 访问器、非 JSON 值、外部进程竞态或其他平台完全等价。

### P11.12d.9a.1 Arborist 扩展清单的规范化与摘要

- [库入口](Vnpm/Api/ArbCanonical.lean)与[安装路径](Vnpm/Package/Extensions.lean)共用 UTF-16 字段排序和拼接。JS 负责读取访问器、字符串转义和数字格式，传递稀疏数组、缺失值及孤立代理项。Lean 生成规范文本并沿用 SHA-512 完整性接口。原生摘要属于信任边界。
- [6 条定理](Vnpm/Proofs/ApiArbCanonical.lean)覆盖排序、同键唯一时任意重排保持文本相同、编码单元范围与缺失值处理。[242 组直接对照](scripts/js/arb-canonical.cjs)比较文本、摘要、访问顺序与错误，另拒绝 6 组非法报文。

### P11.12d.9a.2 选择器、扩展字段和诊断

- [规则读取](Vnpm/Package/Extensions.lean)一次给出错误码、消息、选择器和字段位置。CLI 取前两项，[库](Vnpm/Api/ArbSelectors.lean)通过独立的结果封装还原可枚举的 name 等属性。[JS](workspaces/arb-selectors.cjs)仅传递校验所需的形状和删除标记，保留 ext 引用。
- [8 条定理](Vnpm/Proofs/ApiArbSelectors.lean)涵盖两入口读取一致、成功读取逐项保留原顺序并校验、无版本限制与语义版本命中的必要条件。[1,460 组直接对照](scripts/js/arb-selectors.cjs)和 8 组报文拒绝覆盖复合选择器、宽松范围、新旧命名、不同层次的非法字段与优先级。支持普通数据对象，尚未保证任意代理和嵌套访问器的求值时机。

### P11.12d.9a.3 探测、匹配与冲突

- [查询入口](Vnpm/Api/ArbMatch.lean)复用 Table.wouldMatch 和 Table.select，重叠时支持非抛错探测，同时在精确匹配中报告完整的有序冲突列表。[JS 桥](workspaces/arb-match.cjs)按每次调用时的下标返回原有选择器。
- [8 条定理](Vnpm/Proofs/ApiArbMatch.lean)覆盖下标、命中、唯一匹配、无匹配、冲突充要条件及错误字段。[944 组直接对照](scripts/js/arb-match.cjs)含规则重排、重复公开键、范围交叉、同名冲突和返回身份，另 6 组协议拒绝。

### P11.12d.9a.4 PackageExtensions.apply 和工作区子模块

- [工作区入口](workspaces/arborist/lib/package-extensions.js)保留公开选择器、静态属性、输入与输出引用关系。依赖值、元数据值用[本次调用的下标](workspaces/arb-apply.cjs)往返，[Lean 入口](Vnpm/Api/ArbApply.lean)校验字段和槽位形状并复用安装路径的字段合并。重名和孤立元数据失败保留选择器和属性信息。
- [10 条定理](Vnpm/Proofs/ApiArbApply.lean)覆盖输入边界、重复依赖、跨字段禁止覆盖、同伴替换和元数据约束。[366 组对照](scripts/js/arb-apply.cjs)检查冻结输入、引用、覆盖次序、错误和来源，另 8 组报文拒绝。3 组独立差异中，JS 向空表的 __proto__ 键赋对象会替换该表原型，vnpm 定义自有字段，未触碰全局原型。坏清单中的真值非对象依赖表、符号属性和深层访问器仍需专门核对。

### P11.12d.9a.5 Arborist 子模块 TAP

- [累积入口](scripts/api_arb_tap.py)从固定提交导出到仅有回环的环境，保留工作区的 tap 配置、清理钩子和覆盖率门槛。它检查指定原文件全部导入、实际覆盖的子模块，以及测试、夹具、快照和适配器摘要。独立的完整 60 个原版文件仍由 upstream.py 验证。
- 第一个原文件 test/package-extensions.js 及 2 个[补充文件](scripts/js/tap-arb-extensions.cjs)通过，2 次直接导入均指向开发适配器，4,722 份摘要一致。首次 JS 语句 99.46%、分支 99.18%，补足同名探测的命中与未命中后，语句、分支、函数、行均 100%。这不计作其余 59 个文件或 Lean 的覆盖率。

### P11.12d.9b.1 NpmExtension 文件摘要

- [二进制接口](Vnpm/Runtime/ApiWire.lean)接收同步 hashFile 的原始字节，与 [ci](Vnpm/Runtime/ExtensionHash.lean)共用格式标记与换行前缀。同步和异步调用统一使用[长度校验](workspaces/frame.cjs)。
- [7 条定理](Vnpm/Proofs/ApiArbHash.lean)覆盖前缀和文件的逐字节位置、长度、格式差异与报文，范围截至摘要输入。[207 组对照](scripts/js/arb-hash.cjs)含非 UTF-8 数据、边界长度、非法宿主类型，另 5 组协议拒绝。共用报文的打包、差异、发布、执行 4 库重跑 60 个 TAP 文件通过，JS 覆盖四项 100%。

### P11.12d.9b.2 NpmExtension 发现和读取

- [路径与选择](Vnpm/Api/ArbDiscovery.lean)复用安装入口的显式约束和默认二选一逻辑，区分调用者原根与标准化根。[Linux 文件接口](workspaces/arb-discovery.cjs)逐级按目录描述符打开，拒绝符号链接、多链接、超 64 MiB 和非常规文件，检测短读与 ctime 变化。hasExtensionFile 只检查存在性，未在此处加载代码。
- [9 条定理](Vnpm/Proofs/ApiArbDiscovery.lean)涵盖根与后缀、默认与显式发现、歧义、缺失与报文形状。[640 组直接对照](scripts/js/arb-discovery.cjs)和 9 组保护通过，3 组跨根最终链接、父链接与硬链接原版读到合成文件，vnpm 拒绝。目录描述符检查的假设限于 Linux 本地文件系统。

### P11.12d.9b.3 入口文件身份与加载

- [Lean](Vnpm/Api/ArbLoader.lean)校验发现时的根、路径、格式、摘要与重读摘要，决定 ESM 查询串、CommonJS 模式和导出优先级。[Node 24 适配](workspaces/arb-loader.cjs)用 WeakMap 留存发现记录，在 registerHooks 中提供实测入口字节，最终撤销钩子。仅用于可信项目代码，Node 与同进程代码、导入缓存及传递导入属于信任边界。
- [8 条定理](Vnpm/Proofs/ApiArbLoader.lean)覆盖身份一致与失效、两种加载模式、导出选择、输入形状。[21 组直接对照](scripts/js/arb-loader.cjs)测试相对导入、重复加载、副作用与失败，另 7 组保护。8 组独立差异中，原版在构造后改文件或公开路径会执行新的合成模块，改根或摘要后也仍执行。vnpm 均在入口执行前拒绝。没有执行用户模块。

### P11.12d.9b.4 transformManifest 响应与字段校验

- [宿主](workspaces/arb-transform.cjs)按 structuredClone、接收者、context.log 和 isDeepStrictEqual 的 Node 语义执行受信回调。仅传递显式变更名、允许字段的结构与值类别。[Lean](Vnpm/Api/ArbTransform.lean)复用 Transform.validate 和 returned，保留错误顺序、pkgid 与 field。
- [8 条定理](Vnpm/Proofs/ApiArbTransform.lean)涵盖被禁止的首个字段、校验成功与条目类型、返回键范围、顺序和异常。[456 组对照](scripts/js/arb-transform.cjs)检查有效输出清单、日志、上下文和异常，另 6 组协议拒绝。第 95 组发现无原型表在结果深拷贝后转为普通对象，补齐隔离拷贝后原断言通过。当前不保证有副作用的访问器时序。

### P11.12d.9b.5 NpmExtension 变更记录和缓存

- [入口](workspaces/arborist/lib/npm-extension.js)保留按完整性或来源、名称、版本的标识和 JS Map 身份，命中即返回深拷贝。memoize 为假不写入，仍可读取已有正负结果。比较器使用 JS 深比较，字段过滤、排序、记录与回退标识在 [Lean](Vnpm/Api/ArbChanges.lean) 复用安装路径。
- [8 条定理](Vnpm/Proofs/ApiArbChanges.lean)覆盖受影响名称、UTF-16 顺序、允许字段、记录的充要条件和回退键。[224 组对照](scripts/js/arb-changes.cjs)含 36 组缓存交错、负缓存、错误重试、克隆隔离和输出原型，另 7 组协议拒绝。证明不跨越 JS 的 Map、structuredClone 或自定义扩展执行。

### P11.12d.9b.6 npm-extension.js 原测

- [累积入口](scripts/api_arb_tap.py)新增完整的 test/npm-extension.js 和[加载、同步报文、短读与缓存补充](scripts/js/tap-arb-loader.cjs)。首次断言通过，JS 分支 99.19%。加入缺省构造参数和相对 ESM 依赖，最终 2 个原始文件加 3 个补充文件均通过，4 次导入、4,724 份摘要核对一致，适配层 JS 四项 100%。
- NpmExtension 的 5 个[差分入口](scripts/check_api_arb.py)共 1,548 组直接对照、34 组保护、11 组独立差异。尚未计入主类集成或其他 58 个 Arborist 原版文件。

### P11.12d.9c.1 相对路径、退役标签和归档文件名

- [库接口](Vnpm/Api/ArbPaths.lean)复用旧锁文件的相对路径、文件名解析和事务退役标签规则。JS 负责宿主路径参数错误、Win32 相对路径与 URL.pathname。摘要仅作逻辑标签，未改变实际事务的私有备份位置。
- [9 条定理](Vnpm/Proofs/ApiArbPaths.lean)覆盖共同目录、分隔符、标签字符和长度、归档后缀、仓库段优先与成功版本来源。[1,012 组对照](scripts/js/arb-paths.cjs)和 6 组报文拒绝通过。原测包含强制 win32.relative 的用例。累积 5 个原文件、4 个补充文件、7 次导入、4,725 份摘要及适配层 JS 四项 100%。

### P11.12d.9c.2 大小写不敏感的子节点映射

- [Lean](Vnpm/Api/ArbCaseMap.lean)每次模块初始化导出 102 个无需处理的编码单元。其余键由[原生 Map 适配](workspaces/arborist/lib/case-insensitive-map.js)按 NFKD 和 Unicode 小写规范化，保留最后一次写入的拼写、插入顺序及非字符串身份。
- [8 条定理](Vnpm/Proofs/ApiArbCaseMap.lean)刻画表的精确成员、边界、长度和报文。Node 的规范化与 Map 身份语义是宿主假设。[340 组对照](scripts/js/arb-casemap.cjs)中，256 批穷举 65,536 个单独的 UTF-16 编码单元，其余覆盖混合键、重复写入、清空和两类宿主转换的调用序列，另拒绝 5 组非法报文。累积 6 个原文件与 4 个补充文件通过，8 次导入、4,725 份摘要、适配 JS 四项 100%。

### P11.12d.9c.3 调试开关和多行输出

- [开关与渲染](Vnpm/Api/ArbDebug.lean)处理显式禁用、调试单词、包与生命周期、库根和 TTY 颜色。[适配层](workspaces/arborist/lib/debug.js)保留惰性调用、Node 格式化和标准错误流。
- [7 条定理](Vnpm/Proofs/ApiArbDebug.lean)包括开启充要条件、显式优先级和双行标题。[492 组对照](scripts/js/arb-debug.cjs)及 4 组拒绝通过。用相同摘要镜像原测试，保持相对位置及 chdir 语义。实测有 3 次 MockedModule 加载缺少父路径，仅在单独运行镜像文件的进程里以启动脚本归属，并拒绝任何原库实现加载。累积 7 个原文件、4 个补充文件、16 次加载（调试 8 次）、4,725 份摘要，适配 JS 四项 100%。

### P11.12d.9c.4 可变节点清单和五个辅助索引

- [Lean 读取与替换规则](Vnpm/Api/ArbInventory.lean)与[不可变图](Vnpm/Graph/Inventory.lean)共用许可拼写、单复数顺序、索引字段。[Map 适配](workspaces/arborist/lib/inventory.js)在宿主内执行惰性读取，保留循环对象、getter 和 Set 身份。原库的 delete 不重新提取许可证和资助值，clear 也只清主表，因此公开库查询可能保留旧引用。安装器的不可变索引仍根据当前树构造。
- [11 条定理](Vnpm/Proofs/ApiArbInventory.lean)覆盖原始字段优先、回退、投影、读取停止条件、键唯一和替换判定。JS 的读写、原型和身份语义由[559 组对照](scripts/js/arb-inventory.cjs)、5 组报文拒绝和[额外断言](scripts/js/tap-arb-inventory.cjs)检查。累积 8 个原文件、5 个补充文件、18 次加载、4,726 份摘要，适配 JS 四项 100%。

### P11.12d.9c.5 同步图查询的纯函数通道

- [函数表](Vnpm/Api/ArbPure.lean)同时供单次分发和专用 `--arb-calls` 使用，受限入口仅接受表内的纯查询。[4 条定理](Vnpm/Proofs/ApiArbPure.lean)覆盖键唯一、表外拒绝、成功结果来源与注册约束。[客户端](workspaces/arb-client.cjs)通过专用 Worker 的本地套接字按既有序号协议调用 Lean，空闲 2 秒、显式关闭或进程退出时清理。单次等待上限 30 秒，通道异常丢弃会话，应用错误仍可继续。依赖 Node 的线程、消息、原子通知、事件循环及子进程语义。
- relpath 和 version-from-tgz 使用该通道，既有 1,012 组对照和 6 组拒绝通过。[另 25 组传输检查](scripts/js/arb-client.cjs)包括单次调用对比、重入、拒绝副作用、主动终止子进程后重建、超时清理和进程退出。8 个原文件、6 个补充文件通过，18 次导入、4,727 份摘要，libnpmexec 25 文件也通过，适配 JS 四项 100%。实测同一批 256 个双行渲染由逐次启动 2,257 ms 至含建连 198 ms，热连接 8,192 次用时 739 ms，仅作本机诊断。

### P11.12d.7 补充同步会话与可观察顺序

- [受限分发](Vnpm/Api/ExecPure.lean)只允许 9 个同步操作，复用原有的参数解析、查找、命令规划和策略判断。[4 条定理](Vnpm/Proofs/ApiExecPure.lean)证明接纳方法的精确范围、表外拒绝、成功与规格来源。公开调用[持有会话](workspaces/exec-pure.cjs)至最后一个重叠作业结束，保持入口参数修改顺序及多包清单的查询顺序。单独调用辅助函数仍走单次进程。
- [103 组保护检查](scripts/js/exec-pure.cjs)覆盖并发、失败清理、单次结果对比和拒绝副作用。受影响的 12 组套件复跑，3,199 组直接对照、303 组保护、58 组已知差异通过。libnpmexec 为 9 个上游文件和 17 个补充文件，98 次导入、30 份摘要，适配 JS 四项 100%。

### P11.12d.9d.1 包规格与活对象的边界

- [Lean 规格](Vnpm/Api/ArbSpec.lean)复用包名检查和 Spec 的源分类、版本约束、路径、别名、Git 片段与错误处理。[Result 接口](workspaces/arb-spec.cjs)保留属性顺序、缺失与 null、子规格、名称修改、字符串与 JSON 转换。托管 Git 对象的方法由[校验摘要的两包依赖](scripts/arb_runtime.py)提供，未加载 npm-package-arg 作为实现。对象原型与 getter、URL 库、JS 字符串转换属宿主边界。
- [9 条定理](Vnpm/Proofs/ApiArbSpec.lean)包括缺失值、类型、别名目标、托管来源、错误与成功解析出处。保留包名合法性原命题。[1,079 组对照](scripts/js/arb-spec.cjs)及 8 组报文拒绝通过。累积 8 个原文件、7 个补充文件、18 次加载、4,728 份摘要，适配 JS 四项 100%。尚未验证完整跨平台 URL 语法及所有非标准对象输入。

### P11.12d.9d.2 旧锁文件的规格选择

- [共享决策树](Vnpm/Lockfile/Spec.lean)描述版本、完整性、Git、from、resolved 的回退顺序。CLI 直接执行，库按[导出的指令](Vnpm/Api/ArbLockSpec.lean)惰性读取对象，保留两次取值返回不同结果的行为。无效元数据回退到版本，版本仍无法解析返回空对象。
- [9 条定理](Vnpm/Proofs/ApiArbLockSpec.lean)包括指令编码单射、成功规格源于三个候选字段、版本优先和失败回退。[2,575 组对照](scripts/js/arb-lock-spec.cjs)及 5 组报文拒绝通过。另 3 组有意差异，原版吞下 getter 抛出的 EACCES、EIO、EAPIPROCESS，vnpm 传播带非规格错误码的故障。JS 宿主的读取顺序由测试检查。累积 9 个原文件、8 个补充文件、19 次加载、4,729 份摘要，适配 JS 四项 100%。

### P11.12d.9d.3 边的基准目录与统一来源

- [基准目录和分支选择](Vnpm/Api/ArbResolution.lean)处理覆盖、虚拟根、归档、目录与项目。库的 [consistent-resolve](workspaces/arborist/lib/consistent-resolve.js) 和[虚拟树](Vnpm/Graph/Virtual.lean)共用文件路径、格式分支及协议选择。库使用已验证版本的宿主对象生成托管仓库方法的具体文本，命令行使用 Lean 渲染。
- [9 条定理](Vnpm/Proofs/ApiArbResolution.lean)涵盖分支充要条件、归档父目录、认证时选择 HTTPS、相对路径、Git 与路径无关、绝对规格等价于原有的分类分支及解析失败保留原值。[1,774 组对照](scripts/js/arb-resolution.cjs)、5 组拒绝和 3 组明确的 getter 故障传播差异通过。累积 11 个原文件、9 个补充文件、21 次加载、4,730 份摘要，适配 JS 四项 100%。

### P11.12d.9d.4a 末尾 globstar 与发布时间限制

- 库对照发现现有实现将 `p/**` 匹配到裸包 p，可能无意取消最小发布年龄或 before 限制。[共享的名字匹配](Vnpm/Registry/Exclusion.lean)要求末尾的 globstar 实际消费路径段，仍允许 `@org/**` 和 `@org/**/p` 匹配 `@org/p`。[6 条定理](Vnpm/Proofs/RegistryExclusion.lean)包括单段拒绝、作用域匹配和与实际发布时间过滤的联系。
- 扩充[选版](scripts/check_solve.py)、[过期依赖](scripts/check_outdated.py)、[注册表打包](scripts/check_pack_registry.py)的直连与别名用例。模拟仓库独立重跑 250 棵依赖树、182 组 outdated、279 组注册表打包及 60 组最小发布时间验证通过，保留所有拒绝、请求和文件比较。完整 minimatch 语法尚未覆盖。

### P11.12d.9d.4b 名字模式、别名与最小发布时间

- [库入口](workspaces/arborist/lib/release-age-exclude.js)保留数组空位、身份相等、短路和属性访问次序。[Lean 路由](Vnpm/Api/ArbAge.lean)选择实际注册表别名目标，与 CLI 共用[字符和 UTF-16 匹配](Vnpm/Registry/NameSegment.lean)、[字符组](Vnpm/Registry/NameClass.lean)、[花括号](Vnpm/Registry/NameBrace.lean)和路径段选择。旧实现将 `[!]`、`[^]` 匹配到单字母包名，现保留这些名字的发布时间限制。[字符表检查](scripts/check_chars.py)用固定 Node 的 Unicode 17 对照全部 1,114,112 个码位。
- [10 条定理](Vnpm/Proofs/ApiArbAge.lean)涵盖身份路由、库与实际策略的一致性、长度和资源拒绝、无效区间、星号可到达位置等。[22,232 组直接对照](scripts/js/arb-age.cjs)、9 组保护、12 份原测和 10 份补充文件通过，核验 22 次加载及 4,731 份摘要，JS 四项覆盖率均为 100%。CLI 及求解器另核对 188 组 outdated、315 组注册表打包、96 组相对时间限制和 262 棵依赖树。
- 未证明全体 minimatch 语法等价。畸形嵌套、孤立 UTF-16 代理项与超大输入仍有限制。超过 65,536 个 UTF-16 单元的模式在库中按原版报错，CLI 不用超长通配符放行。若展开超过 100,000 项或累计处理 4,000,000 个字符，则放弃该模式的通配匹配，不使用部分展开结果。严格相等仍先于模式解析。

### P11.12d.9d.5 安装来源与依赖有效性

- [依赖判定](Vnpm/Api/ArbValidity.lean)与[图校验](Vnpm/Graph/Validity.lean)共用宽松 SemVer、文件路径、目录链接、Git 固定提交、锁中字段顺序与命名引用比较。[宿主层](workspaces/arborist/lib/dep-valid.js)按所选操作读取属性，处理对象身份、宿主异常、Git 对象的方法、错误列表及备用要求。通配范围不会读取版本，工作区仍须匹配链接目标，别名递归验证目标。未覆盖任意第三方 SemVer 类实例和非 POSIX 路径语义。
- [11 条定理](Vnpm/Proofs/ApiArbValidity.lean)涵盖目录与图校验的一致性、归档来源、版本接受条件、Git 固定引用及变更、标签来源。[3,718 组直接对照](scripts/js/arb-validity.cjs)及 7 个协议拒绝通过，另有 2 例底层故障有意抛出。累计 13 个原文件、11 份补充、23 次模块加载与 4,732 份摘要通过，适配 JS 四项覆盖率均为 100%。

### P11.12d.9d.6a 可传递的注册表包名

- [名字选择](Vnpm/Api/ArbIdentity.lean)与[实际安装](Vnpm/Install/RegistrySource.lean)共用原始声明选择、peer 分类、根和工作区优先级与别名保留。按有效边解析真实的注册表目标，无法确定时返回空身份，禁止用包自报名字替代。宿主只读取所选的属性并保留错误、迭代和集合顺序。
- [11 条定理](Vnpm/Proofs/ApiArbIdentity.lean)包括原始规格选择、根选择、入选名字充要条件、全部别名保留、无声明和空名字拒绝。[3,363 组直接比较](scripts/js/arb-identity.cjs)、7 组协议拒绝和 3 组差异通过。上游直接返回已经传递的可变 Set。修改其中的名字会影响后续查询。[vnpm](workspaces/arborist/lib/registry-package-name.js)保存私有快照，每次返回独立 Set。补充测试核对一层、两层和五层传递。累积 13 份原测、12 份补充、23 次加载、4,733 份摘要和 JS 四项 100%。包含该库的上游联合测试在下一小步接入。

### P11.12d.9d.6b 改写来源与检查注册表豁免

- [注册表判定](Vnpm/Api/ArbRegistry.lean)与安装主路径共用[来源改写和注册表边界](Vnpm/Install/RegistrySource.lean)。按裸主机或完整来源地址分别核对主机、端口和路径段，逐一校验所有入选名字的来源。宿主沿用 URL 解析与赋值语义，只把地址组成字段与是否含身份信息传给 Lean。[10 条定理](Vnpm/Proofs/ApiArbRegistry.lean)包括改写保留查询串、来源匹配、路径边界、禁止凭据跨来源改写、多个注册表须一致。
- [5,152 组直接对照](scripts/js/arb-registry.cjs)、7 组协议错误和 7 组保护差异通过。上游可把 URL 自带用户名移交给替换主机，也可能认可含身份信息或 file 来源的地址。此库拒绝跨来源转移和这些豁免。独立核验 1,536 组实际来源数据、295 条安装命令和 5 个完整性拒绝。全程使用合成数据。
- 现将[工作区完整基线与适配层复核](docs/UPSTREAM.md#p1112d9-注册表联合测试和未替换的-arborist-类)同时纳入默认差分。原版 60 份文件独立通过。vnpm 累计 14 个上游原文件、13 份补充、25 次改道导入、4,734 份摘要，JS 四项 100%，独立核对 31 个适配文件的 1,722 个计数点。原版 Node 类用于构造输入，尚未计为迁移成功。

### P11.12d.9d.7a 补丁声明的解析与选择

- [选择器](Vnpm/Api/ArbPatches.lean)与安装路径共用[范围比较、精确版本和歧义判定](Vnpm/Resolver/Patches.lean)。公开查询保留属性读取顺序和对象身份。整树解析按文件复用完整性值，处理工作区、非注册表来源、撤销、移除包和未使用的声明。适配层在 Linux 逐级打开目录，拒绝链接、多重硬链接和超过 64 MiB 的补丁，不将文件内容放进命令行。
- [10 条定理](Vnpm/Proofs/ApiArbPatches.lean)覆盖选择结果来自输入、不可比较范围报错、收窄、剩余声明与移除通知。[5,220 组直接对照](scripts/js/arb-patches.cjs)、9 组拒绝、3 组链接差异和 164 个安装命令用例通过。累计 15 份原测、14 份补充、26 次导入和 4,735 份摘要，32 份适配文件的 1,914 个计数点均有命中，JS 四项 100%。补丁实际写入目录的库接口另行迁移。

### P11.12d.9d.7b 逐文件应用补丁

- [库接口](Vnpm/Api/ArbPatchFile.lean)复用安装路径的统一差分解析、上下文精确匹配、换行和文件增删。先解析所有文件，再按顺序处理。语法错误不会写入，后面的文件冲突会保留先前成功的修改。每次应用重新校验目标和操作。宿主按描述符逐级访问 Linux 目录，保留已有文件的权限和独占创建语义。目录移动和最终检查后的并发修改仍要求调用方排除，文件系统出错无跨文件回滚。同步协议限制 JSON 帧为 64 MiB，超出精确整数范围的行号会拒绝。
- [10 条定理](Vnpm/Proofs/ApiArbPatchFile.lean)包括数据结构往返、解析失败、两次检查路径、排他创建、删除前置条件、创建和修改的内容充要条件。未证明 Node 和内核文件操作。[1,684 组直接比较](scripts/js/arb-patch-file.cjs)检查返回值、错误、调用前、立即返回和完成后的完整文件树。9 组协议拒绝及 6 组限制差异均通过。补充检查陈旧的文件描述符、短写和无进展写入。累计 16 份原测、15 份补充、27 次导入、4,736 份摘要和 33 份适配文件的 2,072 个计数点通过，JS 四项 100%。

### P11.12d.9d.7c 补丁父目录的异步顺序

- [Linux 文件操作](workspaces/arborist/lib/patch.js)保留逐层打开的父目录，首次遇到缺失目录时先检查补丁内容。仅缺最后一级时，在交还 Promise 前提交创建请求。缺少多级或父目录已存在时，先异步确认已打开的父目录，避免提前出现目录或文件。已存在的目标仍优先于内容匹配错误。Lean 的解析、路径与补丁决策不变。尚未证明 libuv、目录描述符和内核的并发行为。
- [原始快照差分](scripts/js/arb-patch-file.cjs)在两个明确的工作线程顺序下各运行一次完整用例。调用前、同步返回时和完成后都逐项比较，另断言单级与多级目录的中间状态。每轮 3,372 组直接比较、18 组协议拒绝和 12 组限制差异连续 8 轮通过。[专项 TAP](scripts/js/tap-arb-patch-file.cjs)另查真实请求顺序与错误路径。与 P11.12d.9d.19b 在同一开发树联测时，累计 34 份原测、65 份补充及 98 份适配区文件的 9,243 个计数点通过，JS 四项 100%。两种调度不穷尽所有并发交错。

### P2 补充复核：没有可用本地地址

- [选项验证](Vnpm/Config/Validation.lean)保留配置库发出的参数，区分空地址列表中唯一的 null 与多个备选项组成的字符串。CLI 负责展示，探针按原监听器拼接，同时核对完整参数。写入配置用类型转换后的副本做验证，文件仍保留输入文本。[4 条新定理](Vnpm/Proofs/Validation.lean)检查未分配地址的诊断、空列表拒绝、原始 null 参数和警告来自校验失败的输入。
- [空接口对照](scripts/check_config_local.py)和隔离回环各自通过 7,331 组选项、384 组时区和 141 个 CLI 用例，另复核 67 组配置写入和 191 组校验。默认差分同时执行当前环境和空接口对照。

### P2 补充复核：写入日期与按原文保存

- [日期准备](Vnpm/Runtime/Config.lean)统一选项、环境、文件与配置写入的解析入口。写入路径按输入顺序验证每项，保持校验副本与[原文写入](Vnpm/Commands/Config.lean)分离，避免把 before=0 等可解析日期误报为非法。时区规则仍依赖宿主，未宣称涵盖 V8 的全部非标准日期。
- [4 条新定理](Vnpm/Proofs/Edit.lean)证明删除和赋值不影响其他键，批量操作不触及未指定的键，最后一次赋值按原文保留或按空值删除。[557 个新增命令用例](scripts/check_config.py)复核 31 个键、六种时区条件以及三种配置文件位置，连同已有的 67 个写入用例通过。

### P11.12d.9d.8a 最深可用的安装位置

- [宿主查询](workspaces/arborist/lib/deepest-nesting-target.js)按 [Lean 生成的有序条件](Vnpm/Api/ArbNesting.lean)逐项读取祖先。与[安装位置求解器](Vnpm/Resolver/Relations.lean)共用短路顺序，在项目根、无解析父节点、全局顶层或没有同名 peer 时返回当前对象。宿主保留迭代器关闭和 getter 异常。
- [7 条定理](Vnpm/Proofs/ApiArbNesting.lean)包括属性映射唯一、宿主条件与求解器一致、短路边界、最先命中的有效位置与之前已有节点均为 peer 所有者。[2,648 组直接对照](scripts/js/arb-nesting.cjs)和 4 组协议错误通过。累计 17 份原测、16 份补充、28 次导入、4,737 份摘要、34 份适配文件的 2,090 个计数点通过，JS 四项 100%。

### P11.12d.9d.8b 依赖集合与外部引用

- [分批发现与删除](Vnpm/Api/ArbGather.lean)按对象首次出现的顺序分配位置，只将新节点入队。每一轮逐个检查删除时的外部引用，根据存活节点决定是否重扫。[宿主](workspaces/arb-walk.cjs)保管可变对象和迭代器，只在上游读取属性的时机执行回调，并在同一轮立即反映已移除的节点。假设宿主忠实传递引用以及回调结果。无限扩展对象图的回调仍可能不终止。
- [12 条定理](Vnpm/Proofs/ApiArbGather.lean)覆盖发现范围、成员与无重复、删除依据的时序、结果保持原有顺序、保留闭合子集、非空删除严格缩小集合及重扫充要条件。[4,177 组直接比较](scripts/js/arb-gather.cjs)包括对三节点有向图及起点的 4,096 组穷举。独立取所有出边闭合超集的交、再取其中所有入边闭合子集的并，与两端结果核对。另有 16 组协议拒绝。累计 18 份原测、17 份补充、29 次导入、4,738 份摘要和 36 份适配文件的 2,156 个计数点通过，JS 四项 100%。

### P11.12d.9d.8c 可选依赖的失败范围

- [可选依赖](Vnpm/Api/ArbOptional.lean)和[安装路径](Vnpm/Resolver/Requirements.lean)共用向上跟随必需边、向下保护起点以及不计已失效引用的规则。宿主复用有序遍历，同步访问可变对象。目标在起点集合内时不读取来源的失效状态。
- [11 条定理](Vnpm/Proofs/ApiArbOptional.lean)包括队列保留已发现节点、入边索引一致时移除集合覆盖失败节点和所有直接必需父节点、还有外部活跃使用者时保留共享依赖。[6,757 组直接比较](scripts/js/arb-optional.cjs)中 6,561 组还独立枚举三节点的无自环图、失败点和失效状态，另测循环、共享引用、异常及 4 组协议拒绝。累计 19 份原测、18 份补充、30 次导入、4,739 份摘要和 37 份适配文件的 2,177 个计数点通过，JS 四项 100%。

### P11.12d.9d.8d 同级依赖的入口与有向集合

- [入口选择](Vnpm/Api/ArbPeerSets.lean)与[安装求解](Vnpm/Resolver/Relations.lean)共用有效性、边类型、顶层来源和成员判定。先按双向 peer 连接查找潜在入口，再从每个入口沿有效 peer 出边核对目标。即使两个入口指向相同成员，仍分别遍历并返回独立 Set。
- [9 条定理](Vnpm/Proofs/ApiArbPeerSets.lean)包括有效边条件、起点覆盖、入口及成员来源、每个目标上的完备性。宿主负责 getter、身份与遍历次序。[12,428 组直接比较](scripts/js/arb-peer-sets.cjs)中 12,288 组还用独立的有向闭包检查，另有 7 个协议拒绝。累计 20 份原测、19 份补充、31 次导入、4,740 份摘要及 38 份适配文件的 2,228 个计数点通过，JS 四项 100%。
- 重新构建 dataProbe 后独立对照 524 组标志、632 组关系、4,661 组位置选择及放置、596 组可选集合和 1,084 棵理想树，全部通过。

### P11.12d.9d.8e 依赖标志的传播

- [标志规则](Vnpm/Api/ArbFlags.lean)生成边和链接的访问顺序、源位条件以及八种边组合的保留表。[宿主](workspaces/arborist/lib/calc-dep-flags.js)在可变节点上立即逐位清除，按栈处理变更并在最后处理 devOptional 重叠。首次访问链接目标时即使没有清位也会继续遍历。没有快照化可观察的 getter 与 setter。
- [10 条定理](Vnpm/Proofs/ApiArbFlags.lean)证明角色索引、字段唯一、每轮访问次数、单边结果与原生求解一致、变更严格减少真值位、链接清位、重叠规则与排队条件。对可变宿主、回调终止性与整个算法的等价性仍依靠测试。[9,908 组直接对照](scripts/js/arb-flags.cjs)含两端标志和边的 8,192 组穷举、1,024 组链接与循环、缺失目标、访问顺序和错误，另有 4 组协议拒绝。optional-set 的原测同时使用这两个已迁移模块。累计 21 份原测、20 份补充、33 次导入、4,741 份摘要和 39 份适配文件的 2,307 个计数点通过，JS 四项 100%。

### P11.12d.9d.9a 覆盖规则的继承与冲突

- [规则选择](Vnpm/Api/ArbOverrides.lean)和[依赖图](Vnpm/Graph/OverrideSet.lean)共用按完整键保留最近对象、版本匹配、范围相交与包含关系优先级。[宿主](workspaces/arborist/lib/override-set.js)保留可变规则的父子引用、相等性回调、引用值延迟判断和诊断。读取 Map 键两次时按实际观察重放，即使 getter 改变结果也能保留原有顺序。仍假设规则祖先链和子表递归有限。
- [11 条定理](Vnpm/Proofs/ApiArbOverrides.lean)证明索引为有序子列、无重复与越界、先写遮蔽、稳定键首项完全一致、冲突的区间证据和错误类型。[8,507 组直接比较](scripts/js/arb-overrides.cjs)含 4,096 组独立 Map 枚举，另有 9 组协议拒绝。首次覆盖检查发现别名在右侧的分支缺少命中，补测两个方向后累计 22 份原测、21 份补充、34 次导入、4,742 份摘要和 41 份适配文件的 2,545 个计数点通过，JS 四项 100%。另用重建的 dataProbe 对照 5,482 组声明、有效性、树与覆盖数据。

### P11.12d.9d.9b 可变依赖边

- [Edge](workspaces/arborist/lib/edge.js)从 [Lean 决策树](Vnpm/Api/ArbEdge.lean)加载构造检查、六种类型标志、版本条件、错误顺序和重载动作。Getter 与方法调用在选定分支上即时执行。共用依赖检查、覆盖表、根与本地引用优先顺序、修复字段顺序。保留双向关系、重载传播、解释缓存、对象身份与检查输出。
- [14 条定理](Vnpm/Proofs/ApiArbEdge.lean)证明分支编码解释与原决策一致、类型映射、可选缺失、同级本地冲突优先、打包依赖只看原始要求、选择性覆盖与原生求解器的关系、构造接受及重载传播充要条件。依赖 getter 和调用方回调按约定实现，尚未证明可变图的所有副作用。[5,096 组对照](scripts/js/arb-edge.cjs)和 5 组协议拒绝通过。首轮补充测试因模拟根缺少 realpath 和错误列表而失败，补全节点并加断言后累计 23 份原测、22 份补充、36 次导入、4,743 份摘要和 43 份适配文件的 2,848 个计数点通过，JS 四项 100%。

### P11.12d.9d.9c 依赖图的可读输出

- [打印计划](Vnpm/Api/ArbPrintable.lean)生成字段和访问顺序、节点类型和混合标志，直接调用 [CLI 的边格式](Vnpm/Arborist/Printable.lean)。[宿主](workspaces/arborist/lib/printable.js)在实际对象上分辨链接和虚拟节点，跨分支共享已访问数组，只为重复对象记录位置。排序使用 Node 的英文 Intl.Collator，运行时原型、getter 与检查钩子由宿主提供。
- [12 条定理](Vnpm/Proofs/ApiArbPrintable.lean)覆盖字段唯一、遍历顺序、链接优先、混合标志与依赖图一致、边方向、冲突标识、格式传输和非法来源。[2,758 组比较](scripts/js/arb-printable.cjs)和 8 组协议拒绝通过。累计 24 份原测、23 份补充、38 次导入、4,744 份摘要和 44 份适配文件的 3,049 个计数点通过，JS 四项 100%。重建 vnpm-arborist 后重跑 CLI，382 组匹配，另外单独检查 72 组 V8 日志差异、17 组失败和 12 组写入保护。

### P11.12d.9d.9d 调试模式下的树检查

- [检查次序](Vnpm/Api/ArbTreeCheck.lean)覆盖重复根、外部根、非根库存、库存缺失、非顶层开发依赖、根路径冲突、非链接路径不一致和不可达成员。[宿主](workspaces/arborist/lib/tree-check.js)保留按对象去重、访问日志、遍历顺序和调试开关。假设迭代器有限、同步属性访问忠实，极深图仍受 JS 递归栈限制。
- [10 条定理](Vnpm/Proofs/ApiArbTreeCheck.lean)证明首项失败、成功条件、只读到失败项、诊断字段、重复访问及不可达判定。[5,374 组对照](scripts/js/arb-tree-check.cjs)含 4,096 组多错误组合、1,024 组三节点图、所有关系来源及 93 个逐次打断的读取点，另有 4 组协议拒绝。累计 24 份原测、24 份补充、38 次导入、4,745 份摘要和 45 份适配文件的 3,191 个计数点通过，JS 四项 100%。tree-check 本身已强制检查覆盖。其原测使用 t.mock 和实际 Node、Link，待这两个类就绪后接入第二轮，目前在原版 60 份基线中保留。

### P11.12d.9d.10a Yarn v1 行解析与错误位置

- [原生读取器](Vnpm/Lockfile/Yarn.lean)将行扫描、分词、条目迁移分开，匹配未锚定的 CRLF 行、缺少末行换行、引号内分隔和 UTF-16 下标。单独的冒号不再产生空条目。错误前的最后一个条目仍按全部键入表，后续内容不改变结果。原生表的错误只含位置、行号与内容，宿主 TypeError 另由库接口处理。
- [10 条定理](Vnpm/Proofs/YarnReader.lean)覆盖多键索引、成功前缀、第一处错误及部分表、无条目时拒绝赋值、重置子节和 UTF-16 偏移。[差分](scripts/check_yarn.py)新增 1,152 组，旧二进制在末行冒号上复现漏报，修正后全部 1,356 组以及 1,110 组树到锁文件对照通过。

### P11.12d.9d.10b Yarn 锁文件与可变对象

- [库协议](Vnpm/Api/ArbYarn.lean)复用原生行扫描、引号处理、条目与文件格式和[合并策略](Vnpm/Lockfile/YarnTree.lean)。优先用双方都有的 integrity、resolved、version 判定相容性。匹配前收集的新键登记到 Map，匹配后的新键只增加同一条目的规格。[宿主](workspaces/arborist/lib/yarn-lock.js)保留别名对象、失败现场、自定义分词、英文排序和按层遍历。遍历按同步回调实现，暂未覆盖用户把 addEntryFromNode 改为异步行为的情况。
- [12 条定理](Vnpm/Proofs/ApiArbYarn.lean)包括协议映射、语法错误现场、元数据和子节、别名索引、冲突、版本回退及错误输入。[5,645 组比较](scripts/js/arb-yarn.cjs)含 4,096 组共享和循环图组合，另有 8 组协议拒绝。累计 25 份原测、25 份补充、39 次导入、4,746 份摘要和 46 份适配文件的 3,448 个计数点通过，JS 四项 100%。重建后另跑 1,356 组 Yarn 和 1,110 组锁文件树，全部通过。

### P11.12d.9d.11a Shrinkwrap 节点元数据与 Yarn 提示

- [Lean 协议](Vnpm/Api/ArbLockMeta.lean)与 CLI 共享包字段、标志裁剪、默认源判断和归档别名规则。[对象适配](workspaces/arb-lock-meta.cjs)保留 getter 顺序、浅拷贝、空对象、链接、顶层开发依赖和显式 undefined。已读取 npm 锁文件时不查 Yarn 索引。这里只迁移 metaFromNode、checkYarnLock 和 overrideResolves，尚未接入 Shrinkwrap 类原测。
- [14 条定理](Vnpm/Proofs/ApiArbLockMeta.lean)覆盖字段唯一性、允许覆盖的字段、名称与源选择、短路、互斥标志、归档版本和协议错误。[5,076 组比较](scripts/js/arb-lock-meta.cjs)和 6 组拒绝通过，另有 1,356 组 Yarn 和 1,110 组树转锁文件通过。累计 25 份原测、26 份补充、39 次导入、4,747 份摘要及 48 份适配文件的 3,608 个计数点通过，JS 四项 100%。

### P11.12d.9d.11b Shrinkwrap 旧锁文件转换和按路径读删

- [Lean 协议](Vnpm/Api/ArbLegacyLock.lean)将作用域名称保留为一个键，查找按目录从近至远，指定地址来源、版本推断和依赖类别。[对象适配](workspaces/arb-legacy-lock.cjs)处理链接目标、旧记录恢复、缓存对象、延迟更新、两种表的同步删除。由原版 loadFiles 注入内存锁文件，单独对照转换后的 packages。后续接入真实加载与等待队列。
- [11 条定理](Vnpm/Proofs/ApiArbLegacyLock.lean)包括依赖分类与原生 Legacy.depKey 等价、最近匹配、父路径、短路和错误请求。[1,827 组比较](scripts/js/arb-legacy-lock.cjs)和 5 组协议拒绝通过，另过原生 477 组读取与 1,110 组树转锁文件。累计 25 份原测、27 份补充、39 次导入、4,748 份摘要及 49 份适配文件的 3,833 个计数点通过，JS 四项 100%。

### P11.12d.9d.11c Shrinkwrap 文档格式和冲突合并

- [库协议](Vnpm/Api/ArbLockDocument.lean)与原生读取器共享冲突标记、三路切分、格式和错误位置。[变更计划](Vnpm/Lockfile/ConflictPlan.lean)按反向删除、替换、添加排列，区分数组删除前后的下标。[对象适配](workspaces/arb-lock-document.cjs)保留原生 JSON 解析异常、格式符号、属性顺序及 undefined 回退值。CLI 的纯 JSON 合并仍通过 Conflict.merge 处理，二者在超出 JSON 表达能力的对象上未主张等价。
- [12 条定理](Vnpm/Proofs/ApiArbLockDocument.lean)包括允许编辑项的排列、删除逆序、格式、深度和协议错误。[2,369 组比较](scripts/js/arb-lock-document.cjs)与 5 组拒绝、477 组锁文件、1,110 组树转锁文件、libnpmversion 的 12 份 TAP 通过。累计 25 份原测、28 份补充、39 次导入、4,749 份摘要及 51 个适配文件的 3,930 个计数点通过，JS 四项 100%。

### P11.12d.9d.11d Shrinkwrap 隐藏锁文件时效

- [Lean 协议](Vnpm/Api/ArbHiddenLock.lean)复用 CLI 的 Hidden.Fact.problem、extra 和 missing，目录更新时间容差 10 ms。按目录类型分别处理作用域、包和 node_modules，补查 .store 与未被链接覆盖的工作区。[宿主](workspaces/arb-hidden-lock.cjs)通过异步 stat、readdir 和 readlink 收集事实，保留可观察的异步错误。
- [10 条定理](Vnpm/Proofs/ApiArbHiddenLock.lean)覆盖时效条件、边界、错误优先级、覆盖判据、观察顺序、额外目录去重及协议错误。[168 个临时目录](scripts/js/arb-hidden-lock.cjs)逐例对比原版隐藏加载，核对前后内容、链接、权限、时间与 inode，另过 6 组拒绝和原生 73 组时效检查。累计 25 份原测、29 份补充、39 次导入、4,750 份摘要及 52 份适配文件的 4,002 个计数点通过，JS 四项 100%。

### P11.12d.9d.11e Shrinkwrap 加载、重置和节点更新

- [类入口](workspaces/arborist/lib/shrinkwrap.js)接入静态与实例加载、重置、格式、Yarn 提示、节点元数据、按路径读删和 add 等待队列。[Lean 协议](Vnpm/Api/ArbLockLoad.lean)控制版本优先级、古老格式判定、旧表转换和已知字段匹配。[运行时](Vnpm/Runtime/ApiPack.lean)用现有 readPackage 与 normalizeChecked 读取可选根清单，不执行清单脚本。
- [11 条定理](Vnpm/Proofs/ApiArbLockLoad.lean)包括文件顺序、隐藏模式、CLI 版本选择一致性、冲突拒绝与错误消息。[3,502 组对照和 7 组拒绝](scripts/js/arb-lock-load.cjs)包含原生读取 477 组和隐藏检查 73 组的全部文件样例，另有延迟写入、重复调用和 getter 顺序。累计 25 份原测、30 份补充、39 次导入、4,751 份摘要及 53 份适配文件的 4,271 个计数点通过，JS 四项 100%。尚未将整份上游 shrinkwrap.js 原测记入适配层。

### P11.12d.9d.11f Shrinkwrap 的 Yarn 边更新

- [Lean 决策](Vnpm/Api/ArbLockEdge.lean)区分有效边、缺失字段、索引可用性与版本、完整性、来源冲突，对默认 Yarn 源复用原生地址转换。[宿主](workspaces/arb-lock-edge.cjs)原地更新匹配的条目和节点，保留用户实现的 getter、setter、文件相对路径和不同于 undefined 的 null 语义，再登记路径等待刷新。
- [9 条定理](Vnpm/Proofs/ApiArbLockEdge.lean)覆盖判定、完整节点短路、版本冲突和默认源。[3,906 组对照及 5 组拒绝](scripts/js/arb-lock-edge.cjs)通过。累计 25 份原测、31 份补充、39 次导入、4,752 份摘要和 54 份适配文件的 4,352 个计数点通过，JS 四项 100%。

### P11.12d.9d.11g Shrinkwrap JSON 字段和输出格式

- [Lean 排序](Vnpm/Api/ArbLockFormat.lean)采用值类型、首选键下标和英文排序位置。[宿主](workspaces/arb-lock-format.cjs)以现有 ICU 排序提供同优先级键的次序，保留共享引用、循环异常、toJSON、数字键、格式参数和换行替换。直接在代入相同 toJSON 的两端比较，后续接入 commit。
- [10 条定理](Vnpm/Proofs/ApiArbLockFormat.lean)覆盖解码位置、排序、下标排列及唯一性、对象优先级、同序键和协议错误。[1,340 组对照和 5 组拒绝](scripts/js/arb-lock-format.cjs)通过。累计 25 份原测、32 份补充、39 次导入、4,753 份摘要及 55 份适配文件的 4,419 个计数点通过，JS 四项 100%。

### P11.12d.9d.11h Shrinkwrap 旧版依赖树写出

- [库协议](Vnpm/Api/ArbLegacyWrite.lean)与[原生构建器](Vnpm/Lockfile/Rebuild.lean)共享有效入边的层次和末段、归档与 Git 判定、地址保留和文件要求的相对路径算法。[宿主](workspaces/arb-legacy-write.cjs)按有效边排序，处理对象与链接、按当前分支的 realpath 去环、排除 peer 要求、保留兄弟分支的共享目标。这里只比较 commit 返回值中的旧表和根级字段，现代 packages 表另测。
- [11 条定理](Vnpm/Proofs/ApiArbLegacyWrite.lean)覆盖优先级、来源互斥、根与链接、标志、要求和错误。[1,360 组对照及 5 组拒绝](scripts/js/arb-legacy-write.cjs)通过，另过 477 组锁文件和 1,110 组树转锁文件。累计 25 份原测、33 份补充、39 次导入、4,754 份摘要及 56 份适配文件的 4,602 个计数点通过，JS 四项 100%。

### P11.12d.9d.11i Shrinkwrap 提交、升级和字段选择

- [Lean 决策](Vnpm/Api/ArbLockCommit.lean)控制树与等待队列、陈旧或无版本的不可用节点、版本选择、投影和共享警告。[宿主](workspaces/arb-lock-commit.cjs)重建根和库存，保留实例 data 与返回值各自的浅拷贝语义，接入 commit、toJSON 和 toString。原版 Node、Link 和 calcDepFlags 在两端仅用于生成相同的输入。
- [10 条定理](Vnpm/Proofs/ApiArbLockCommit.lean)覆盖丢弃条件、隐藏分支、原生 needsUpgrade 等价、升级结果与协议错误。[2,711 组比较](scripts/js/arb-lock-commit.cjs)包含 550 组文件、1,110 组图、1,024 组库存和重复提交等，另过 5 组拒绝。原生 181 组保存和 1,110 组树转文件通过。累计 25 份原测、34 份补充、39 次导入、4,755 份摘要和 57 份适配文件的 4,745 个计数点通过，JS 四项 100%。

### P11.12d.9d.11j Shrinkwrap 与 Yarn 保存

- [Lean 判定](Vnpm/Api/ArbLockSave.lean)覆盖序列化后的转换提示、Yarn 缺失和空值的区别、写入目标、隐藏目录和缺失错误。[宿主](workspaces/arb-lock-save.cjs)复用文档描述符检查，保留已有普通文件的权限。明确差异是拒绝非常规文件、多重硬链接和非目录的隐藏父项。隐藏目标仅容忍路径不存在，其他错误向调用者传播，不递归删除已有内容。信任调用者指定的项目路径和父目录在操作期间稳定。
- [10 条定理](Vnpm/Proofs/ApiArbLockSave.lean)、[187 组比较和 9 组保护](scripts/js/arb-lock-save.cjs)通过。包括 181 组逐次保存的返回值、警告、文件字节、模式和状态，另过原生 181 组保存和 1,110 组树转锁文件。接入整份上游 test/shrinkwrap.js，仍由原版提供输入 Node、Link 和 Arborist。累计 26 份原测、36 份补充、42 次导入、4,757 份摘要和 59 份适配文件的 4,923 个计数点通过，JS 四项 100%。

### P11.12d.9d.12 增删依赖声明

- [Lean 操作表](Vnpm/Api/ArbDependencies.lean)与[原生声明编辑](Vnpm/Package/Dependencies.lean)复用类型映射、冲突清单和警告。[可变接口](workspaces/arborist/lib/add-rm-pkg-deps.js)保留导出 Map 的实时顺序、通配符更新、peer 元数据引用、dev 同步和 bundle 去重及 ICU 排序。新增键为自有数据属性，不修改继承来的元数据。
- [10 条定理](Vnpm/Proofs/ApiArbDependencies.lean)覆盖类型往返、默认表和原生字段对应、冲突排除、通配符、peer 和错误。[2,698 组对照和 6 组保护](scripts/js/arb-dependencies.cjs)、960 组原生声明、360 组范围通过。累计 27 份原测、37 份补充、43 次导入、4,758 份摘要和 60 份适配文件的 5,079 个计数点通过，JS 四项 100%。

### P11.12d.9d.13a Node 的标志、工作区和省略规则

- [短路组合](Vnpm/Api/ArbDecision.lean)按先后次序执行多组「全部成立」条件。[标志规则](Vnpm/Api/ArbNodeFlags.lean)和[节点属性](workspaces/arb-node-flags.cjs)覆盖项目根与根链接目标、工作区、安装脚本、重置及清除标志和顶层省略条件。[重置树](workspaces/arborist/lib/reset-dep-flags.js)按库存顺序访问断开分支。现阶段以相同的接收对象测试方法和 getter，Node 构造器稍后接入。
- [12 条定理](Vnpm/Proofs/ApiArbNodeFlags.lean)涵盖通用条件树的语义、空集合短路及求解器找到顶层时与原生 shouldOmit 的对应。[2,170 组对照和 5 组拒绝](scripts/js/arb-node-flags.cjs)通过，跟踪 getter 和 Set.has 的访问顺序。累计 27 份原测、38 份补充、43 次导入、4,759 份摘要和 62 份适配文件的 5,161 个计数点通过，JS 四项 100%。

### P11.12d.9d.13b Node 名称、祖先与解析

- [Lean 标识和查找规则](Vnpm/Api/ArbNodeInfo.lean)覆盖根名称、别名、作用域与普通目录、当前子节点和向上查找。[节点属性](workspaces/arb-node-info.cjs)由 Node 路径库提供路径分段，保留 ancestry 惰性迭代、两类父节点及全局顶层的假值语义。入边只用现有规格解析器分类。
- [9 条定理](Vnpm/Proofs/ApiArbNodeInfo.lean)包含与原生 Graph.Node.pkgid 的对应、目录充要条件、查找短路和错误。[4,353 组对照和 5 组拒绝](scripts/js/arb-node-info.cjs)涵盖 1,022 种父链、名称、版本、目录和入边。累计 27 份原测、39 份补充、43 次导入、4,760 份摘要和 63 份适配文件的 5,275 个计数点通过，JS 四项 100%。

### P11.12d.9d.13c Node 的捆绑依赖归属

- [Lean 搜索规则](Vnpm/Api/ArbNodeBundle.lean)决定已访问节点、父链、显式声明和入边的查询顺序，区分项目根与依赖内的包。[节点接口](workspaces/arb-node-bundle.cjs)在递归查询间共享同一份数组或 Set，只接受与当前父节点相同的入边归属。
- [9 条定理](Vnpm/Proofs/ApiArbNodeBundle.lean)包含已访问时与原生 lookup 的对应、短路和进入入边查询的充要条件。[13,824 组对照和 5 组拒绝](scripts/js/arb-node-bundle.cjs)覆盖循环、跨层引用、访问序列与二次查询。累计 27 份原测、40 份补充、43 次导入、4,761 份摘要和 65 份适配文件的 5,335 个计数点通过，JS 四项 100%。

### P11.12d.9d.13d Node 依赖解释与引用

- [Lean 决策](Vnpm/Api/ArbNodeExplain.lean)覆盖项目根、包名选择、错误、委托、环和入边筛选。[节点接口](workspaces/arb-node-explain.cjs)在展开前收集符合条件的边，区分主结果缓存、来源转交、路径内复访和每次独立展开的链接。
- [9 条定理](Vnpm/Proofs/ApiArbNodeExplain.lean)包括入边过滤与原生 Graph.Explain.retained 的对应。[8,192 组对照和 5 组拒绝](scripts/js/arb-node-explain.cjs)通过，比较键次序、重复引用、错误消息、路径和筛选期间修改集合等行为。累计 27 份原测、41 份补充、43 次导入、4,762 份摘要和 66 份适配文件的 5,422 个计数点通过，JS 四项 100%。

### P11.12d.8e.4 配置纯函数的可复用进程

- [20 个纯函数](Vnpm/Api/ConfigPure.lean)供同步会话和普通分发共同使用。发现项目和文件写入不在同步表中。[适配层](workspaces/config-client.cjs)按当前 JavaScript 环境和安装路径共享一个冻结的通信接口，模块重载后仍可复用。工作线程空闲或退出时关闭，配置和结果不跨调用缓存。假设宿主和同一 JS 环境中的代码可信。
- [7 条定理](Vnpm/Proofs/ApiConfigPure.lean)检查名称唯一、查表范围、结果来源和拒绝。19 组专项套件共 7,115 直接、140 保护和 2 个差异用例通过。配置 TAP 19 文件、195 次导入、24 份摘要连续三轮通过，四项覆盖率 100%。两个耗时最长的原测在本机三轮均低于 9 秒，原限时为 30 秒。[原始超时与复验记录](docs/UPSTREAM.md)保留了首次结果及另行复跑的 libnpmexec。

### P11.12d.7g.4 复用执行库的树参数检查

- [执行库投影](Vnpm/Api/ExecPure.lean)加入 exec.options，复用[原有树参数验证](Vnpm/Api/TreeOptions.lean)，不开放额外的文件或锁操作。[构造入口](workspaces/exec-actual.cjs)沿用同步事件顺序，独立调用仍使用单次进程。[新增 3 条定理](Vnpm/Proofs/ApiExecPure.lean)覆盖原函数等价、缺少堆容量和地址错误优先级。
- [通信测试](scripts/js/tap-exec-channel.cjs)加强返回值、错误、参数写回与退出监听器检查。libnpmexec 两轮均通过 26 份 TAP、98 次导入和 30 份摘要，registry.js 文件用时 17,933.409 和 17,832.6 ms，保留 30 秒限时。共享构造逻辑的 libnpmfund、libnpmpack、libnpmdiff 共 32 份 TAP 通过。15 组执行库专项共 3,227 直接、522 保护和 64 差异用例通过。

### P11.12d.9d.13e Node 的可执行文件与手册路径

- [Lean 规则](Vnpm/Api/ArbNodeBins.lean)归一化名称和目标、保留 JS 数字键序，选择局部或全局目录、平台后缀与手册节。[路径接口](workspaces/arb-node-bins.cjs)使用宿主路径库，将来源限制在必需字段。无效手册条目会舍弃全部手册路径，并停止后续读取。只生成名称，没有文件操作。
- [11 条定理](Vnpm/Proofs/ApiArbNodeBins.lean)覆盖目录、后缀、键和目标的充要条件、手册末段与协议错误。[4,689 组对照和 7 组拒绝](scripts/js/arb-node-bins.cjs)通过，上游平台开关在 Linux 上覆盖了 Windows 后缀分支，未验证真实 Windows 路径。累计 27 份原测、42 份补充、43 次导入、4,763 份摘要和 67 份适配文件的 5,506 个计数点通过，JS 四项 100%。

### P11.12d.9d.13f Node 入边覆盖和按名刷新

- [Lean 决策](Vnpm/Api/ArbNodeOverrides.lean)覆盖实际生效的覆盖、根依赖冲突、增删边和按名刷新的条件。[节点接口](workspaces/arb-node-overrides.cjs)保留覆盖对象、日志、元数据回调、重新计算的顺序和清空后的 undefined。普通子节点和文件系统子节点共用刷新起点。
- [11 条定理](Vnpm/Proofs/ApiArbNodeOverrides.lean)包含原生 protect 拒绝时的判定、错误码和完整消息对应。[8,168 组直接对照和 5 组拒绝](scripts/js/arb-node-overrides.cjs)通过，包括 4,096 组刷新查询。累计 27 份原测、43 份补充、43 次导入、4,764 份摘要和 68 份适配文件的 5,675 个计数点通过，JS 四项 100%。

### P11.12d.9d.13g Node 工作区和依赖加载

- [Lean 规则](Vnpm/Api/ArbNodeDeps.lean)选择 peer、peerOptional、生产、可选和开发依赖的加载顺序，并检查源节点和存储位置。[节点接口](workspaces/arb-node-deps.cjs)维护工作区映射及对象别名，分别处理换包和换工作区时的断边、重连和入边刷新。
- [8 条定理](Vnpm/Proofs/ApiArbNodeDeps.lean)包括工作区保留与图模型 attach 一致、开发依赖条件及路径缺失时跳过存储查询。[6,155 组对照和 5 组拒绝](scripts/js/arb-node-deps.cjs)核对访问次序、同名覆盖、失效边和出错后的部分结果。累计 27 份原测、44 份补充、43 次导入、4,765 份摘要和 69 份适配文件的 5,800 个计数点通过，JS 四项 100%。

### P11.12d.9d.13h Node 等价、替换和去重

- [Lean 决策](Vnpm/Api/ArbNodeRelations.lean)处理内容匹配顺序、候选覆盖、可忽略的 peer、依赖组内部引用和去重版本顺序。[节点接口](workspaces/arb-node-relations.cjs)复用 Edge、gather-dep-set 和参数解析，保留短路与非布尔返回值。单独测试 satisfies 字符串入口时提供临时源节点的最小接收器，整类接入后需另测真实构造。
- [11 条定理](Vnpm/Proofs/ApiArbNodeRelations.lean)包括普通节点的判定与 Resolver.sameContent 一致及版本比较对应。[9,048 组对照和 6 组拒绝](scripts/js/arb-node-relations.cjs)通过，包括循环、外部引用、无效版本、链接和短路。累计 27 份原测、45 份补充、43 次导入、4,766 份摘要和 70 份适配文件的 5,951 个计数点通过，JS 四项 100%。

### P11.12d.9d.13i Node 构造数据与同步清单

- [Lean 规则](Vnpm/Api/ArbNodeData.lean)选择来源、同步清单步骤、文件来源回退、标志和挂接前的入链处理。[实现](workspaces/arb-node-data.cjs)按构造顺序读取选项，保留清单自身和嵌套对象的引用，使用原生 Inventory、覆盖、目录名与来源解析。完整父子和根重挂接另列。
- [14 条定理](Vnpm/Proofs/ApiArbNodeData.lean)覆盖选项、声明类型、标志顺序和与 Normalize.attributes 的同步标识对应。[11,780 组对照和 5 组拒绝](scripts/js/arb-node-data.cjs)通过，其中包括 9,216 组清单读写轨迹、2,560 组构造选项和 4 组对象可变性场景。累计 27 份原测、46 份补充、43 次导入、4,767 份摘要和 71 份适配文件的 6,242 个计数点通过，JS 四项 100%。

### P11.12d.9d.13j 父节点、移动和替换

- [Lean 规则](Vnpm/Api/ArbNodeMove.lean)判定 node_modules 末尾名称、父关系不变的情况、元数据登记条件及调试错误优先级。[接口](workspaces/arb-node-move.cjs)先移除旧索引，再刷新入链和两类子节点，最后恢复位置索引。替换还会转移子节点并分离旧目标。
- [10 条定理](Vnpm/Proofs/ApiArbNodeMove.lean)包括普通和作用域后缀、末尾分隔符、错误优先级及自引用短路。[4,869 组对照和 6 组拒绝](scripts/js/arb-node-move.cjs)在根赋值边界记录路径、旧父关系和回调，包括中文和交错分隔符。累计 27 份原测、47 份补充、43 次导入、4,768 份摘要和 72 份适配文件的 6,465 个计数点通过，JS 四项 100%。

### P11.12d.9d.13k Node 根挂接与整类构造

- [Lean 规则](Vnpm/Api/ArbNodeRoot.lean)复用 Graph.Location.dependency，判定新旧父关系、顶层收养、真实路径配对、依赖刷新和原链接目标迁移。[根设置器](workspaces/arb-node-root.cjs)按对象身份先分离整组再重挂，保留索引、元数据回调和调试检查。[Node](workspaces/arborist/lib/node.js)通过原型描述符组合前述实现并接入构造、展示与 inspect。尚缺 querySelectorAll 和完整 node.js 原测。
- [11 条定理](Vnpm/Proofs/ApiArbNodeRoot.lean)包括祖先查找和顶层收养位置的一致性、子位置键唯一性和链接不收养子节点。[639 组真实 Node 对照和 5 组拒绝](scripts/js/arb-node-root.cjs)覆盖 512 组跨树变更、120 组构造和 7 组字符串及 Edge 查询并比较展示。累计 27 份原测、48 份补充、43 次导入、4,769 份摘要和 74 份适配文件的 6,798 个计数点通过，JS 四项 100%。

### P11.12d.9d.13l Link 与树检查原测

- [Lean 规则](Vnpm/Api/ArbLink.lean)选择链接来源、初始和后续目标、分离与覆盖传播。[Link](workspaces/arborist/lib/link.js)继承 Node，使用同一元数据索引和链接槽，对覆盖遍历按已解析目标去重。保留无路径时的临时链接、后挂接和相对 file 地址。
- [10 条定理](Vnpm/Proofs/ApiArbLink.lean)覆盖来源优先级、切换模式和短路。[2,704 组对照和 5 组拒绝](scripts/js/arb-link.cjs)包括 400 组目标生命周期和 2,304 组带循环或链接的覆盖遍历。接入原版 link.js、tree-check.js，并让另 10 份原测直接导入原生 Node 或 Link。累计 29 份原测、49 份补充、65 次导入、4,770 份摘要和 75 份适配文件的 6,974 个计数点通过，JS 四项 100%。测试间接使用的 Arborist 入口仍是参考端，未计为整库通过。

### P11.12d.9d.14a 查询分组与起始节点

- [解析器](Vnpm/Graph/Query/Parser.lean)区分省略参数和显式空括号。[共享求值器](Vnpm/Graph/Query/Evaluate.lean)区分首组、后续空组、每组的首个简单选择器和组合符后的候选集。后续组以组合符开头时没有初始左操作数。
- [新增 4 条定理](Vnpm/Proofs/Selector.lean)覆盖输入来源和空组后直接子节点选择为空。新增 [Lean 回归](Tests/Selector.lean)、[18 组 CLI](scripts/check_query_cli.py) 和 [85 组图对照](scripts/check_selectors.py)，总计 210 组 CLI、1,100 组依赖图对照通过，保留原有的 158 个上游本地选择器。

### P11.12d.9d.14b 查询计划与对象关系

- [Lean 编译器](Vnpm/Api/ArbQueryPlan.lean)使用共享解析器、候选集规则和组合符，将可执行选择器交给[对象接口](workspaces/arb-query-plan.cjs)。按对象去重，按位置排序，保留链接、循环边、作用域、嵌套筛选、依赖类别、临时缺失节点和异常。属性、版本及元数据筛选由后续模块接入。
- [13 条定理](Vnpm/Proofs/ApiArbQueryPlan.lean)包括直接子节点与图模型匹配、分组来源、继承和解析错误。[8,832 组直接对照和 5 组拒绝](scripts/js/arb-query-plan.cjs)在同一批对象上核对身份和顺序。累计 29 份原测、50 份补充、65 次导入、4,771 份摘要和 76 份适配文件的 7,252 个计数点通过，JS 四项 100%。

### P11.12d.9d.14c 查询属性、版本与路径

- [Lean 匹配](Vnpm/Api/ArbQueryMatch.lean)复用 Matcher、VersionTest、范围解析和路径通配。[接口](workspaces/arb-query-match.cjs)保留属性读取顺序、数组查找和 JS 大小写转换，只传需要的字段，保留空版本告警及无效范围错误。
- [8 条定理](Vnpm/Proofs/ApiArbQueryMatch.lean)包括输入合法性、相等与前缀、共享版本判定和通配路径接受条件。[7,186 组直接对照和 7 组拒绝](scripts/js/arb-query-match.cjs)遍历上游 158 个本地选择器，扩展属性与版本操作组合。累计 29 份原测、51 份补充、65 次导入、4,772 份摘要和 77 份适配文件的 7,364 个计数点通过，JS 四项 100%。

### P11.12d.9d.14d 查询可更新版本

- [Lean 判定](Vnpm/Api/ArbQueryUpdates.lean)复用 CLI 的较新版本、版本变化和范围选择逻辑。保留排序前的单元素特例、构建标签和非法输入错误。[异步接口](workspaces/arb-query-updates.cjs)按名称共用同一次读取和数组，按日期和豁免项限制发布记录，按入边记录范围内外的版本。时间解析、属性求值和 Promise 调度由宿主负责。
- [13 条定理](Vnpm/Proofs/ApiArbQueryUpdates.lean)包括排序成功时所有键构成原列表的排列，日期分支条件、预发布处理、范围命中和互补。[2,520 组直接对照和 6 组拒绝](scripts/js/arb-query-updates.cjs)使用进程内的合成版本表，核对读取次数、共享数组、日志和嵌套求值。累计 29 份原测、52 份补充、65 次导入、4,773 份摘要和 78 份适配文件的 7,467 个计数点通过，JS 四项 100%。

### P11.12d.9d.14e 查询公告元数据

- [Lean 判定](Vnpm/Api/ArbQueryNotices.lean)复用 CLI 的版本范围解析和分类条件。[对象接口](workspaces/arb-query-notices.cjs)延迟读取，按首次可见顺序对名称和版本去重，保留匹配记录引用，嵌套查询可复用上层已获得的响应。测试在独立进程内提供合成记录，验证选项、读取次数、筛选、错误及未命中时已有字段不变。
- [10 条定理](Vnpm/Proofs/ApiArbQueryNotices.lean)覆盖根与私有节点短路、选择条件编译、通配和显式分类、版本交集及错误顺序。[2,024 组直接对照和 6 组拒绝](scripts/js/arb-query-notices.cjs)通过。累计 29 份原测、53 份补充、65 次导入、4,774 份摘要和 79 份适配文件的 7,550 个计数点通过，JS 四项 100%。

### P11.12d.9d.14f Node 查询入口

- [查询入口](workspaces/arborist/lib/query-selector-all.js)组合前述 Lean 选择器和 [Packument](Vnpm/Api/Packument.lean) 请求策略，延迟加载元数据传输，保留导出函数名称、参数个数与异步接口。[共用响应处理](workspaces/pack-response.cjs)分离日期转换和限长读取。把 `Node.querySelectorAll` 接到相同路径。
- [216 组回环差分](scripts/js/arb-query.cjs)核对请求方法、路径、头、原始请求体、响应、对象变化、日志及异常，只在比较时替换 HTTP 日志耗时，原始记录仍保留。上游 `test/query-selector-all.js` 的 181 个选择器和附加用例通过，构造原始树用的 Arborist 主类仍来自原版。累计 30 份原测、56 份补充、66 次导入、4,777 份摘要和 88 份适配文件的 8,193 个计数点通过，JS 四项 100%。`libnpmpack` 12 份 TAP 文件通过。

### P11.12d.9d.14g Node 原测与快照

- [测试驱动](scripts/api_arb_tap.py)镜像未修改的 `test/node.js` 和路径辅助文件，保留 `t.mock` 的相对导入关系。[导入检查](scripts/js/api-tap.cjs)让 libtap 从原入口名定位快照，验证加载的文件和源摘要，沿用 28 条上游快照。新增[辅助函数对照](scripts/js/tap-arb-node-fixture.cjs)检查 Map 键和路径值。
- 累计 31 份原测、57 份补充、74 次导入、4,778 份摘要和 89 份适配区文件的 8,232 个计数点通过，JS 四项 100%。本步验证 Linux 路径和本机分支。

### P11.12d.9d.15 进度跟踪器

- [Lean 状态转换](Vnpm/Api/ArbTracker.lean)决定添加、复用、前进、完成和异常，输出计数和结束标志。[对象接口](workspaces/arborist/lib/tracker.js)保持继承、实例私有表、键和显示名、嵌套调用及事件发出与删除的先后。沿用原版完成父项时传递完整子键的二次查找行为。
- [10 条定理](Vnpm/Proofs/ApiArbTracker.lean)覆盖分支充要条件、重复添加、完成标志及连续添加并完成子任务的计数关系。[4,650 组操作序列和 8 组拒绝](scripts/js/arb-tracker.cjs)包含重入、抛错、非字符串键和 250 个子项。累计 32 份原测、58 份补充、75 次导入、4,779 份摘要和 90 份适配区文件的 8,292 个计数点通过，JS 四项 100%。

### P11.12d.9d.16 路径缓存

- [Lean 决策](Vnpm/Api/ArbRealpath.lean)按深度、命中、根、父项和文件状态选择分支。[接口](workspaces/arborist/lib/realpath.js)复用同一读请求、Stats 和拒绝结果，处理相对与绝对链接。与原版的一处明确差异是省略深度时从零计数，避免原版 `undefined + 1` 成为 `NaN` 后不再比较上限。对环形链接仅在给定数字深度时执行原版，省略深度的有界返回由 vnpm 单独验证。
- [12 条定理](Vnpm/Proofs/ApiArbRealpath.lean)包括两棵决策树编码、短路访问、缓存命中、链接自指和数值深度下上行时剩余步数递减。[1,333 组直接对照和 6 组拒绝](scripts/js/arb-realpath.cjs)验证临时项目的缓存调用、顺序、身份、并发与同步和异步异常。累计 32 份原测、59 份补充、75 次导入、4,780 份摘要和 91 份适配区文件的 8,371 个计数点通过，JS 四项 100%。

### P11.12d.9d.17 隔离安装节点和链接

- [Lean 字段表](Vnpm/Api/ArbIsolated.lean)确定初始化顺序、引用字段与可选标志的读取方式，复用普通节点的脚本标志。[对象接口](workspaces/arborist/lib/isolated-classes.js)逐实例分配集合，保留节点与链接不同的真实路径和目标赋值语义。完整 `isolated-mode.js` 和重建流程留待主类接入。
- [10 条定理](Vnpm/Proofs/ApiArbIsolated.lean)覆盖字段唯一性、分配表编码、字段触发条件和共享规则。[4,223 组直接对照和 5 组拒绝](scripts/js/arb-isolated.cjs)遍历两种对象各 2,048 组选项组合，核对属性描述符、访问轨迹、对象身份和异常。累计 32 份原测、60 份补充、75 次导入、4,781 份摘要和 92 份适配区文件的 8,463 个计数点通过，JS 四项 100%。

### P11.12d.9d.18a 安装差异动作

- [Lean 决策](Vnpm/Api/ArbDiffAction.lean)区分缺失、根节点、捆绑、版本与补丁变化、可执行文件和元数据。[构造接口](workspaces/arb-diff-action.cjs)按需读取属性并检查路径，记录字段保持原版顺序。元数据的格式匹配复用固定的 SSRI 库，不对该库本身作形式化声明。
- [9 条定理](Vnpm/Proofs/ApiArbDiffAction.lean)包含短路、缺少可执行文件、CLI 元数据观察下的稳定性以及已有包决策与 `Install.action` 的一致性。[14,557 组直接对照和 5 组拒绝](scripts/js/arb-diff-action.cjs)包含属性读取抛错、空值、构造结果、元数据组合。累计 32 份原测、61 份补充、75 次导入、4,782 份摘要和 93 份适配区文件的 8,543 个计数点通过，JS 四项 100%。

### P11.12d.9d.18b 差异筛选范围

- [Lean 筛选规则](Vnpm/Api/ArbDiffScope.lean)给出根及链接边匹配、起点顺序、子项入栈顺序和两侧节点的过滤条件。[对象遍历](workspaces/arb-diff-scope.cjs)依次查看两棵树的库存表，保留各筛选项独立的访问集合，在最后追加多余子项。
- [10 条定理](Vnpm/Proofs/ApiArbDiffScope.lean)包括筛选与短路、起点唯一性和任意两组依赖表的入栈、出栈与成员条件。[10,240 组直接对照和 5 组拒绝](scripts/js/arb-diff-scope.cjs)比较 `Diff.calculate` 的有序集合、引用身份、属性访问与异常。累计 32 份原测、62 份补充、75 次导入、4,783 份摘要和 94 份适配区文件的 8,645 个计数点通过，JS 四项 100%。

### P11.12d.9d.18c 差异树

- [Lean 规则](Vnpm/Api/ArbDiffTree.lean)与 [CLI](Vnpm/Install/Diff.lean)共用两侧路径合并函数，接收 JS 按键身份分配的索引。决定根链接、空对、捆绑移动和未变化项展开。[Diff.calculate](workspaces/arborist/lib/diff.js)用显式栈维护子项顺序和后序汇总，复用筛选和动作规则，保留父对象、移除项、叶子、未变化项、重挂载和停用副作用。
- [12 条定理](Vnpm/Proofs/ApiArbDiffTree.lean)覆盖分支、键集合、序列前缀、两侧无重复时的唯一性、协议成功和拒绝。[16,527 组直接对照和 7 组拒绝](scripts/js/arb-diff-tree.cjs)包含引用图、真实节点和工作区链接。上游 `test/diff.js` 原测通过，加载虚拟树使用的主类尚为原版。累计 33 份原测、63 份补充、78 次导入、4,784 份摘要和 95 份适配区文件的 8,791 个计数点通过，JS 四项 100%。

### P11.12d.9d.19a 依赖放置判定

- [Lean 判定](Vnpm/Api/ArbPlacement.lean)给出已有与空位置、同包请求、版本比较、两次替换、遮蔽和 peer 迁移的短路顺序。[CanPlaceDep](workspaces/arborist/lib/can-place-dep.js)保留调用方的节点、边、Symbol、递归路径、缓存、子项顺序与调试快照。[17 条定理](Vnpm/Proofs/ApiArbPlacement.lean)检查实际导出规则，其中候选异常、版本顺序和 peer 冲突结果与 CLI 的 `Context.step`、`compareVersions`、`Step.finish` 对照。宿主对象的可变状态和调用次序由测试检查。
- [38,116 组直接对照、6 组协议拒绝](scripts/js/arb-placement.cjs)覆盖 32,768 种替换条件、4,096 张含环小图、版本异常和属性访问顺序。上游 `test/can-place-dep.js` 连同冲突子树快照通过。累计 34 份原测、64 份补充、80 次导入、4,785 份摘要与 97 份适配文件的 9,131 个计数点通过，JS 四项 100%。

### P11.12d.9d.19b 放置冲突与归属

- [Lean](Vnpm/Api/ArbPlaceConflict.lean)按工作区、项目、普通入边、间接 peer 入口判断归属，给出完整放置、强制回退、警告与拒绝的优先级。[9 条定理](Vnpm/Proofs/ApiArbPlaceConflict.lean)包括任意候选列表的选择结果与 `Resolver.Place.select` 一致，已成功或强制时不再查询归属。[JS](workspaces/arb-place-conflict.cjs)保持错误字段顺序、警告事件、冲突标记及第一个有当前节点的 peer 说明。
- [6,656 组对照和 5 组拒绝](scripts/js/arb-place-conflict.cjs)比较原版 `PlaceDep` 相关方法的取值、副作用和异常，构造器尚未接入。累计 34 份原测、65 份补充、80 次导入、4,786 份摘要及 98 份适配文件的 9,239 个计数点通过，JS 四项 100%。

### P11.12d.9d.19c 旧依赖清理

- [Lean 筛选规则](Vnpm/Api/ArbPlacePrune.lean)区分旧依赖、失效边、同层 peer、可改放到下层的入口和去重递归。[JS 调用边界](workspaces/arb-place-prune.cjs)保留原对象、重挂顺序、物理目录与文件系统子树顺序及重算来源。先记录待检查对象，替换后再检查引用，仍受其他节点使用的依赖保留。
- [12 条定理](Vnpm/Proofs/ApiArbPlacePrune.lean)覆盖导出判定、短路和 CLI 依赖收集的两个可达范围。[4,608 组直接对照和 5 组协议拒绝](scripts/js/arb-place-prune.cjs)包含环、无效边、外部使用者和替换前后的调用轨迹。累计 34 份原测、66 份补充、80 次导入、4,787 份摘要与 99 份适配文件的 9,369 个计数点通过，JS 四项 100%。

### P11.12d.9d.19d 应用放置决策

- [Lean](Vnpm/Api/ArbPlace.lean)控制已有依赖跳过、向上查找的停止位置、保留、循环链接、下层清理与待放置的 peer。调用 [PlaceDep](workspaces/arborist/lib/place-dep.js) 会改变真实节点与边，保留选项顺序、扩展记录身份、检查历史、警告与重算集合。[14 条定理](Vnpm/Proofs/ApiArbPlace.lean)包括与 CLI 的 `alreadyValid`、`boundary`、`effective` 一致，以及报错与冲突的短路性质。
- [4,614 组直接对照和 5 组拒绝](scripts/js/arb-place.cjs)含 512 棵真实节点图，独立断言其中 64 次跳过、176 次单独新增、48 次单独替换和 224 次连同 peer 一起放置。上游 `test/place-dep.js` 保留原始树、警告与冲突快照。累计 35 份原测、67 份补充、85 次导入、4,788 份摘要与 100 份适配文件的 9,608 个计数点通过，JS 四项 100%。

### P11.12d.9d.20 平台信号与进程监听器

- [Lean](Vnpm/Api/ArbSignals.lean)给出不同平台的有序信号名、容量调整和转发条件。[监听器](workspaces/arborist/lib/signal-handling.js)保留可替换的 process、首次处理后的卸载、并行注册、退出前重发和平台不支持的事件语义。[9 条定理](Vnpm/Proofs/ApiArbSignals.lean)验证清单唯一性、平台成员、监听容量和最后一个监听器的转发条件。
- [1,162 组直接对照和 8 组拒绝](scripts/js/arb-signals.cjs)使用模拟进程，比较事件、警告、卸载后监听器与重发参数。原始 `signals.js` 和 `signal-handling.js` 测试通过，平台名模拟不代表不同系统实机测试。累计 37 份原测、68 份补充、89 次导入、4,789 份摘要与 102 份适配区文件的 9,678 个计数点通过，确认加载两份原始快照，JS 四项 100%。

### P11.12d.9d.21 包元数据缓存

- [Lean](Vnpm/Api/ArbPackumentCache.lean)与 CLI 复用默认容量日志，按堆限制求容量、按连续读取的大小决定是否收录和估重。[JS](workspaces/arborist/lib/packument-cache.js)复用已校验的 lru-cache 11.5.2，保留自定义系数、非整数及动态类型的 JS 运算、键身份、淘汰和重新加入事件。[10 条定理](Vnpm/Proofs/ApiArbPackumentCache.lean)涵盖默认整数容量、阈值、估重取整与不收录项。未证明宿主浮点及 LRU 内部实现。
- 上游无独立同名测试。[3,992 组对照、11 组协议拒绝](scripts/js/arb-packument-cache.cjs)含 2,048 组连续增删、淘汰顺序与状态对象断言。累计 37 份原测、69 份补充、89 次导入、4,790 份摘要与 103 个适配区文件的 9,748 个计数点通过，JS 四项 100%。

### P11.12d.9d.22 枚举安装元数据

- [Lean](Vnpm/Api/ArbInstallScripts.lean)复用来源形状、磁盘脚本规范化和锁文件提示文本。[库入口](workspaces/arborist/lib/install-scripts.js)按需读取清单、检查 binding.gyp 和版本，区分文件缺失与内容无法解析。仅返回事件文本，不运行脚本。重复加载共享纯计算通道，保留各自的节点、模拟依赖和目录读取。[11 条定理](Vnpm/Proofs/ApiArbInstallScripts.lean)核对事件次序、原生构建条件、版本与 `Review.enumerate` 的回退。
- [8,454 组直接对照和 7 组协议拒绝](scripts/js/arb-install-scripts.cjs)检查真实文件、冻结对象、读取次序和异常。保持上游原测字节不变，按解析后的文件名关联 node-gyp 的 24 次模拟，另查 24 次加载的监听器回收。累计 38 份原测、70 份补充、113 次导入、4,791 份摘要与 106 个适配区文件的 9,863 个计数点通过，JS 四项 100%。

### P11.12d.9d.23a 包身份与来源

- [Lean 规则](Vnpm/Api/ArbScriptIdentity.lean)决定注册表来源、共享存储路径边界、直接与别名入边、链接一致性和精确版本列表。[对象读取](workspaces/arb-script-identity.cjs)依次处理归档名、入边与链接，保留来源顺序、短路与显示回退。[11 条定理](Vnpm/Proofs/ApiArbScriptIdentity.lean)包含 CLI 的存储区与注册表判断一致性、别名优先及版本列表条件。
- [8,168 组对照和 7 组拒绝](scripts/js/arb-script-identity.cjs)覆盖路径、链接、边、属性读取和来源形状。累计 38 份原测、71 份补充、113 次导入、4,792 份摘要与 107 个适配区文件的 10,042 个计数点通过，JS 四项 100%。本步只提取身份，完整匹配入口另验。

### P11.12d.9d.23b 来源匹配和策略结果

- [Lean](Vnpm/Api/ArbScriptPolicy.lean)复用 CLI 的包版本、仓库范围和可记录来源判断，合并允许、拒绝和待审三种结果。[JS](workspaces/arborist/lib/script-allowed.js)传递调用者的未指定版本回退值，保留路径语义和原对象读取顺序。[17 条定理](Vnpm/Proofs/ApiArbScriptPolicy.lean)覆盖未知版本、精确列表、拒绝优先、置换不变及在相同命中项下与 CLI 判定的一致性。仓库范围沿用既有更严格的 CLI 规则，未声明任意输入都与上游等价。
- [5,724 组直接比较和 10 组非法输入](scripts/js/arb-script-policy.cjs)覆盖直接依赖、别名、本地目录、远程归档的静态元数据与规则冲突。上游 `script-allowed.js` 保留原始模拟与断言。累计 39 份原测、72 份补充、116 次导入、4,793 份摘要和 109 个适配区文件的 10,193 个计数点通过，JS 四项 100%。未运行包内脚本。

### P11.12d.9d.24 待审列表与严格模式报告

- [Lean](Vnpm/Api/ArbReview.lean)判定是否遍历库存、是否跳过节点，复用 CLI 的事件与严格模式报告格式。宿主[逐项迭代](workspaces/arborist/lib/unreviewed-scripts.js)保留节点引用和读取顺序，分别处理未审核、明确允许、明确拒绝及无事件的包。[12 条定理](Vnpm/Proofs/ApiArbReview.lean)覆盖与 `Review.pending` 的对应、短路、错误文本及非法事件。只列出元数据。
- [6,410 组对照和 8 组协议拒绝](scripts/js/arb-review.cjs)含重复节点、缺失 linksIn、不同忽略选项、稀疏数组、属性读取和异常。累计 40 份原测、73 份补充、118 次导入、4,794 份摘要和 110 个适配区文件的 10,271 个计数点通过，JS 四项 100%。

### P11.12d.7d.1 缓存锁的等待起点

- 诊断两次子进程退出次序差异时，本机 240 次单独同步检查的耗时中位数约 17 ms、最大约 27 ms。原库遇忙延迟约 100 ms 开始重试。vnpm 原先在同步检查返回后才安排退避，可能赶上持有者退出。[计时](workspaces/libnpmexec/lib/with-lock.js)改为在取得快照后即开始，沿用 Lean 的过期、所有权与退避判断，提前返回或抛错也取消计时器。
- [新增断言](scripts/js/tap-exec-lease.cjs)核对登记、检查、触发、取消、重新获取的实际顺序和异常对象。libnpmexec 26 份 TAP、98 次导入和 30 份摘要通过，四项覆盖率 100%。原 28 组直接比较、82 组保护和 6 组差异连续 10 轮通过，保留 130 ms 等待、退出事件和流断言。调度仍由操作系统决定，未证明不同进程退出通知的全局顺序。

### P11.12d.9d.25a 主类入口及选项

- [类导出](workspaces/arborist/lib/index.js)与[构造器](workspaces/arborist/lib/arborist/index.js)保留事件、可变输入、构造顺序、各实例缓存和子类引用。[Lean](Vnpm/Api/ArbConstructor.lean)复用注册表地址处理，确定工作区冲突、安装策略、可选锁版本和错误次序。[11 条定理](Vnpm/Proofs/ApiArbConstructor.lean)涵盖全局策略短路、CLI 可接受的版本和磁盘版本边界。
- [4,370 组直接比较、6 组协议拒绝](scripts/js/arb-constructor.cjs)含 getter、Proxy、符号键、缓存与输入身份。累计 41 份原测、74 份补充、124 次导入、4,795 份摘要和 112 个适配区文件的 10,400 个计数点通过，JS 四项 100%。入口暂限已有方法，未声明所有树操作已接入。四处原版准备树的调用单独核验，见[回归记录](docs/UPSTREAM.md)。

### P11.12d.9d.25b 工作区节点和依赖集合

- [Lean](Vnpm/Api/ArbWorkspaceSet.lean)与 CLI 共用工作区警告和依赖遍历，确定根边、工作区外的依赖、入边来源和额外节点的末轮合并。[实例](workspaces/arb-workspace-set.cjs)保留节点身份、链接目标、遍历时的读序和重复筛选项。排除工作区的遍历用显式栈，范围为同步的 Arborist 节点。[11 条定理](Vnpm/Proofs/ApiArbWorkspaceSet.lean)包含成员等价、无重复、保留前缀和非法编号拒绝。
- [4,104 组直接比较、13 组拒绝](scripts/js/arb-workspace-set.cjs)含 4,096 棵图的三种集合与属性访问次序。首次发现非迭代输入的异常消息保留了不同的参数名，恢复原签名后通过。累计 41 份原测、75 份补充、124 次导入、4,796 份摘要和 113 个适配区文件的 10,522 个计数点通过，JS 四项 100%。

### P11.12d.9d.26a 虚拟树工作区映射

- [Lean](Vnpm/Api/ArbWorkspaceMap.lean)与 CLI 共用模式前缀处理，控制排除和重新包含的顺序、跨组拼接及阻止项。宿主[映射](workspaces/arb-workspace-map.cjs)复用已校验的 minimatch 10.2.5，保持包键顺序、路径去重和同名覆盖。[10 条定理](Vnpm/Proofs/ApiArbWorkspaceMap.lean)涉及成员充要条件、子序列、相邻排除、重复命中和协议错误。通配符库与宿主路径行为属于测试边界。
- [4,158 组对照和 9 组拒绝](scripts/js/arb-workspace-map.cjs)直接对照固定版本的 `@npmcli/map-workspaces.virtual`，保留重复读序。累计 41 份原测、76 份补充、124 次导入、4,797 份摘要和 114 个适配区文件的 10,602 个计数点通过，JS 四项 100%。

### P11.12d.9d.26b 装载清单和命令名

- [Lean](Vnpm/Api/ArbManifest.lean)复用 CLI 的 `Normalize.withBins`，处理目录条目、重名命令、私有字段、脚本字段和可选依赖。[本地读取](workspaces/arb-manifest.cjs)复用原始 JSON 的位置、换行及缩进解析，清单不走锁文件冲突合并。继续使用已校验的 glob 13.0.6，只读取元数据。[11 条定理](Vnpm/Proofs/ApiArbManifest.lean)涉及从输入到规范化、目录项筛选、字段保留与私有字段移除。
- [4,126 组比较、8 组协议拒绝](scripts/js/arb-manifest.cjs)包含清单内容、符号字段、无效文件、目录发现和原文件不变，参考对象为 `@npmcli/package-json.normalize` 暴露的路径和数据。累计 41 份原测、77 份补充、124 次导入、4,798 份摘要和 115 个适配区文件的 10,672 个计数点通过，JS 四项 100%。

### P11.12d.9d.26c 磁盘工作区与同名冲突

- [Lean](Vnpm/Api/ArbWorkspaceDisk.lean)规范化目录模式、消除同一路径的重复命中，与 CLI 共用同名冲突报告。[工作区发现](workspaces/arb-workspace-disk.cjs)保持英文排序、模式优先级和 Map 原键，沿用固定的 glob 和 minimatch。Arborist 的 `setWorkspaces` 仅在得到非空映射时修改节点。[10 条定理](Vnpm/Proofs/ApiArbWorkspaceDisk.lean)含目录后缀、拒绝空组、成功和重名错误的充要条件及输出长度。
- [801 组比较、8 组协议拒绝](scripts/js/arb-workspace-disk.cjs)含目录缺失、符号链接、无效清单、重复模式、同名包和既有映射的保留。累计 41 份原测、78 份补充、124 次导入、4,799 份摘要和 116 个适配区文件的 10,743 个计数点通过，JS 四项 100%。

### P11.12d.9d.26d 锁文件根边一致性

- [Lean](Vnpm/Api/ArbVirtualEdges.lean)给出六类根依赖的次序、应否比较、可选 peer 归类、类型和规格的短路判断。[适配层](workspaces/arb-virtual-edges.cjs)原位修改锁文件声明，保持对象身份，按名称核对现有边并检测多余根边。[11 条定理](Vnpm/Proofs/ApiArbVirtualEdges.lean)含六类完整无重复、读取短路、字符串规格下的匹配充要条件和同名不同类无法同时满足。
- [4,114 组直接比较与 6 组协议拒绝](scripts/js/arb-virtual-edges.cjs)在相同的轻量根对象上对照上游 `loadVirtual`，保留读序、锁对象变化和异常，另测工作区绝对路径。累计 41 份原测、79 份补充、124 次导入、4,800 份摘要和 117 个适配区文件的 10,811 个计数点通过，JS 四项 100%。

### P11.12d.9d.26e 从锁文件恢复虚拟依赖树

- [装载入口](workspaces/arborist/lib/arborist/load-virtual.js)接入缓存、已有元数据、根指派、工作区、分批创建节点和链接、外部目标清单、旧版捆绑归属与标记重算。未找到目标和无锁的结果由 [Lean](Vnpm/Api/ArbVirtual.lean)给出。[14 条定理](Vnpm/Proofs/ApiArbVirtual.lean)包括与 CLI 的 `requireVirtual`、`Virtual.link` 和 `Flags.fromLock` 的对应、五个标记复制无遗漏无重复、根和显式节点保护。对象修改与磁盘操作通过差分验证。
- [225 组完整图对照和 10 组协议拒绝](scripts/js/arb-virtual.cjs)覆盖根来源、三个类别的链接错误、缓存、工作区改名和标记组合，记录对象身份、出入边、锁对象、原始文件内容及时间。新增未改动的 `test/arborist/load-virtual.js`，按实际解析路径验导入，禁止回落到上游实现。累计 42 份原测、80 份补充、127 次导入、3 份直接确认读取的原快照、4,801 份摘要和 118 个适配区文件的 10,979 个计数点通过，JS 四项 100%。

### P11.12d.9d.27a 实际树的目录枚举和祖先查找

- [Lean](Vnpm/Api/ArbActualPaths.lean)区分直接子包与祖先目录搜索，保留枚举顺序、统一分隔符、处理作用域内隐藏包和根目录。[磁盘适配](workspaces/arb-actual-paths.cjs)按作用域顺序读取，读取错误向调用方传递。CLI 与 API 共用 [祖先边界](Vnpm/Graph/Ancestors.lean)，覆盖 POSIX 文件名中的反斜杠。[11 条定理](Vnpm/Proofs/ApiArbActualPaths.lean)涉及可见性充要条件、子序列、最近命中和边界。
- [8,389 组直接对照、8 组协议拒绝](scripts/js/arb-actual-paths.cjs)使用 `@npmcli/fs.readdirScoped`、`common-ancestor-path`、`walk-up-path` 和上游装载器的过滤条件。仅验证 POSIX 解析路径。累计 42 份原测、81 份补充、127 次导入、3 份确认读取的原快照、4,802 份摘要和 119 个适配区文件的 11,002 个计数点通过，JS 四项 100%。

### P11.12d.9d.27b 实际树装载和根迁移

- [Lean](Vnpm/Api/ArbActual.lean)选择缓存、扫描、工作区映射和补链、扩展、缺失边、文件系统父节点、根迁移和全局补依赖的执行顺序。[装载器](workspaces/arborist/lib/arborist/load-actual.js)共享待完成请求，完成标记和覆盖规则重算后才公布树。[扫描](workspaces/arb-actual-scan.cjs)和[项目处理](workspaces/arb-actual-project.cjs)保留节点、链接、目录缓存与回调的实际身份。[26 条定理](Vnpm/Proofs/ApiArbActual.lean)涉及步骤唯一性和先后关系、全局与隐藏锁互斥、查找条件、存储节点及各分支短路。宿主 IO、回调与对象更新属于差分边界。
- [155 组比较与 9 组协议拒绝](scripts/js/arb-actual.cjs)检查并发和重复请求、根迁移、错误对象复用、回调、链接、作用域、隐藏锁和两种扩展叠加。保留原始图顺序和磁盘文件，不运行依赖中的脚本。增加完整原测 `test/arborist/load-actual.js`，单独核实 libtap 模拟键和导入位置。累计 43 份原测、82 份补充、131 次导入、4 份确认读取的原快照、4,803 份摘要和 122 个适配区文件的 11,447 个计数点通过，JS 四项 100%。

### P11.12d.9d.27c 用 vnpm 装载的树复跑四个使用方

- [二次验证](scripts/api_arb_trees.py)保留四个原测使用上游准备树的全部断言与计数。另在同一隔离检出中逐字复制测试文件，以不同 TAP 编号运行同级副本，复用原始快照路径和 fixture。逐个进程检查实际加载器的覆盖率语句，确认能进入 vnpm 装载器，禁止加载上游库。前后校验已收集的覆盖率记录、测试和运行时文件。
- 4 份复跑均通过，核对 15 次导入、3 份原始快照和 11 个必需模块。Diff 两次进入虚拟树装载，查询两次、Yarn 两次和 Shrinkwrap 35 次进入实际树装载。这四份文件仍按 43 份原测中的 4 份计数。原 82 份补充测试、131 次导入和适配区四项 100% 检查保持独立。

### P11.12d.9d.28a 引擎与平台

- [Lean](Vnpm/Api/ArbInstallChecks.lean)与 CLI 共用语义版本与平台列表判定，修正实际值以 ! 开头时混合排除列表的误匹配。[适配层](workspaces/arb-install-checks.cjs)保留异常类型和字段，读取本机 ldd 文本或回退到进程报告，恢复原设置。文件、报告和对象访问属宿主边界。[14 条定理](Vnpm/Proofs/ApiArbInstallChecks.lean)涵盖引擎强制选项、排除优先、畸形尾部、未知平台和 libc 来源。
- [8,627 组直接比较与 10 组协议拒绝](scripts/js/arb-install-checks.cjs)及 [CLI 检查](scripts/check_pick.py)通过。累计 43 份原测、83 份补充、131 次导入、4 份确认读取的原快照、4,804 份摘要，以及 123 个适配区文件的 11,584 个计数点通过，JS 四项 100%。保留另 4 份树使用方复测。此处仅核验安装条件，尚未接入完整的理想树构造。

### P11.12d.9d.28b 理想树参数与名称校验

- [Lean](Vnpm/Api/ArbIdealSettings.lean)决定空请求、全局前置条件、更新格式和修改判定，复用 [CLI 的错误构造](Vnpm/Resolver/Requests.lean)。[适配层](workspaces/arb-ideal-settings.cjs)保留更新对象和数组身份，按顺序解析参数，在验证移除项前发布更新状态。[12 条定理](Vnpm/Proofs/ApiArbIdealSettings.lean)检验决策、短路、名称充要条件、错误字段和 CLI 的修改判定及解析结果。
- [2,248 组直接对照、11 组协议拒绝](scripts/js/arb-ideal-settings.cjs)检查上游首个跟踪器前的参数行为。修复不可迭代移除对象的原生异常消息，记录代理的读写顺序，防止比较工具本身追加代理访问。内部构造步骤暂未作为完整构造器公开。43 份原测、84 份补充、131 次导入、4 份确认读取的原快照、4,805 份摘要和 124 个适配区文件的 11,667 个计数点通过，JS 四项 100%，另 4 份树使用方复测通过。

### P11.12d.9d.28c 理想树安装条件

- [Lean](Vnpm/Api/ArbIdealChecks.lean)决定必需包省略、根包 devEngines、可选分支停用、严格模式和内部错误的优先级。[适配层](workspaces/arb-ideal-checks.cjs)对必需包使用宿主平台，对活跃的可选包使用目标平台并忽略强制安装。复用可选集遍历并保留共享子依赖。[12 条定理](Vnpm/Proofs/ApiArbIdealChecks.lean)覆盖判定互斥、短路、失败分支及与 CLI 条件的一致性，互斥结论以观察值不变为前提。保留 EAPI 系列内部异常直传。
- [4,116 组直接对照与 6 组协议拒绝](scripts/js/arb-ideal-checks.cjs)借助原版公开构造器准备相同的空树，在标记计算结束时提供合成清单。测试候选侧在原版检查之前调用 vnpm 并中止原版流程，核对逐项访问、警告、异常和停用顺序。独立 TAP 不借用原版初始化。累计 43 份原测、85 份补充、131 次导入、4 份确认读取的原快照、4,806 份摘要，125 个适配区文件的 11,731 个计数点通过，JS 四项 100%，另 4 份树使用方复测通过。

### P11.12d.9d.28d 安装条件、补丁和工作区扩展警告的顺序

- [Lean](Vnpm/Api/ArbIdealFinish.lean)生成收尾步骤、工作区判定与提示，共享 [CLI 的文本](Vnpm/Resolver/ExtensionRules.lean)。[执行器](workspaces/arb-ideal-finish.cjs)在安装条件和补丁处理成功后检查工作区，跳过链接，仅在非根目标检查模块文件是否存在。[11 条定理](Vnpm/Proofs/ApiArbIdealFinish.lean)检查步骤唯一性和顺序、链接和根的短路以及命令行消息的一致性。
- [117 组直接比较与 9 组协议拒绝](scripts/js/arb-ideal-finish.cjs)通过。在原版空树构建到达标记计算终点后注入相同工作区，候选侧从该点起独立执行收尾。CLI 另有 76 组项目扩展、580 组模块安装、8 组单独的部分解包和 112 组本地注册表对照通过。累计 43 份原测、86 份补充、131 次导入、4 份确认读取的原快照、4,807 份摘要和 126 个适配区文件的 11,794 个计数点通过，JS 四项 100%，另 4 份树使用方复测通过。

### P11.12d.9d.28e 理想树的扩展刷新与清单叠加

- [Lean](Vnpm/Api/ArbIdealExtensions.lean)规定模块与声明式扩展顺序、从磁盘重算的条件、跳过和重新取包的规则。[适配层](workspaces/arb-ideal-extensions.cjs)在每轮开始单独收集清单，按边的现有顺序重新排队来源节点，再移除受影响节点。锁内清单的试用结果不进入完整清单缓存。仅对受信任项目启用模块加载，测试只使用自建模块。[11 条定理](Vnpm/Proofs/ApiArbIdealExtensions.lean)验证短路、顺序、已有记录优先，以及与 CLI 对旧清单和摘要变化的判定关系。
- [128 组比较及 6 组协议拒绝](scripts/js/arb-ideal-extensions.cjs)核对公开入口初始化后的两轮刷新、摘要和入队来源身份，以原版两个公开扩展类的连续调用对照完整清单处理。累计 43 份原测、87 份补充、131 次导入、4 份确认读取的原快照、4,808 份摘要和 127 个适配区文件的 11,892 个计数点通过，JS 四项 100%，另 4 份树使用方复测通过。

### P11.12d.9d.28f 依赖队列与初次遍历

- [Lean](Vnpm/Api/ArbIdealQueue.lean)判定初次入队条件、插入、重排和深度优先级。[队列](workspaces/arb-ideal-queue.cjs)迭代遍历、按身份去重，复用排序直到真正插入。保留宿主数组稳定排序、比较时的属性访问和 Intl.Collator 英文次序，未证明各平台排序库等价。[11 条定理](Vnpm/Proofs/ApiArbIdealQueue.lean)覆盖忽略可选 peer 的条件、短路、深度决定的三个分支和 CLI 的判定关系。
- [1,024 组对照、6 组协议拒绝](scripts/js/arb-ideal-queue.cjs)在公开入口提供含自环和共享节点的夹具，逐次核对边、深度、路径和出队属性读取。首轮夹具把同一个根包装为另一对象，多访问一次，修正对象引用后通过。补充 20,000 层遍历、等价路径、重复入队和插入后重排。累计 43 份原测、88 份补充、131 次导入、4 份确认读取的原快照、4,809 份摘要和 128 个适配区文件的 11,964 个计数点通过，JS 四项 100%，另 4 份树使用方复测通过。

### P11.12d.9d.28g 理想树初始化

- [Lean](Vnpm/Api/ArbIdealInit.lean)选择根节点类型、锁文件读取或重置、补入实际树和采用的版本。[装载步骤](workspaces/arb-ideal-init.cjs)处理文件系统根与链接目标、空清单回退、工作区、元数据格式推断及队列初值。补树使用另一实例，遍历后发布理想树并清空虚拟树。[12 条定理](Vnpm/Proofs/ApiArbIdealInit.lean)涵盖全局条件、失败分支、短路以及与 CLI 锁和初始来源选择的一致性。
- [164 组直接比较与 6 组协议拒绝](scripts/js/arb-ideal-init.cjs)在原版初始化结束时截取图，逐项核对实例身份、失败和目录状态。首轮 TAP 未触及从非空实际树采用指定版本的分支，新增版本 2 断言后通过。累计 43 份原测、89 份补充、131 次导入、4 份确认读取的原快照、4,810 份摘要和 129 个适配区文件的 12,081 个计数点通过，JS 四项 100%，另 4 份树使用方复测通过。

### P11.12d.9d.28h 依赖标记与清理

- [Lean](Vnpm/Api/ArbIdealFlags.lean)确定何时重置标记、重新计算、清空根标记及清理，决定是否传播加载失败和显式清理时工作区外节点的选择。[适配层](workspaces/arb-ideal-flags.cjs)保留树的原始迭代器和回调，复用标记和可选集实现。[12 条定理](Vnpm/Proofs/ApiArbIdealFlags.lean)验证先后关系、自动清理的充要条件、短路及与 CLI 的清理关系。显式清理需完整构造和 reify，暂以替身记录委托参数与调用顺序。
- [812 组比较与 10 组拒绝](scripts/js/arb-ideal-flags.cjs)包括原版公开构造器 256 组标记、40 组显式清理、512 组以原版可选集组合的失败顺序及 4 组元数据异常。累计 43 份原测、90 份补充、131 次导入、4 份确认读取的原快照、4,811 份摘要和 130 个适配区文件的 12,147 个计数点通过，JS 四项 100%，另 4 份树使用方复测通过。

### P11.12d.9d.28i 选择待处理依赖边与就近复用

- [规则](Vnpm/Api/ArbIdealProblems.lean)区分缺失与无效的 peerOptional，依次考虑捆绑、加载失败、工作区、刷新与显式请求。[证明](Vnpm/Proofs/ApiArbIdealProblems.lean)把传输后的选择规则与 CLI 的 Resolver.problem 对齐，并验证失败时短路和复用条件。可变节点的引用身份、子节点广度优先遍历仍由[适配层](workspaces/arb-ideal-problems.cjs)负责。
- [768 组直接比较、6 组协议拒绝](scripts/js/arb-ideal-problems.cjs)借助公开构树的队列计时事件，观察 256 组属性读取与被选边、512 组复用搜索的访问次序和进入放置或继续解析的分支。两侧共用原版前置构树，仅验该阶段。累计 43 份原测、91 份补充、131 次导入及 4 份切换加载器复测通过。7 条新增定理的传递公理检查通过。

### P11.12d.9d.28j 指定更新与全局包

- [规则](Vnpm/Api/ArbIdealUpdates.lean)判定本地入队、依赖者资格、全局扫描、显式选择和链接目标。[适配层](workspaces/arb-ideal-updates.cjs)按原顺序通知跟踪器、复用已安装包名称过滤、保留符号链接的直接目标。仅在目录扫描阶段按上游处理读取失败。[9 条定理](Vnpm/Proofs/ApiArbIdealUpdates.lean)覆盖两种模式互斥、顶层及缺失属性短路与依赖描述。
- [454 组直接比较和 7 组拒绝](scripts/js/arb-ideal-updates.cjs)含 64 组本地选择和 390 组固定初始输入的全局更新，见[前置加载次序记录](docs/UPSTREAM.md)。累计 43 份原测、92 份补充、131 次导入、4 份切换加载器复测和新增定理传递公理检查通过。

### P11.12d.9d.28k 新增依赖、标签与路径

- [规则](Vnpm/Api/ArbIdealAdd.lean)给出显式标签、清单请求、发布时间、固定版本和相对文件路径分支。[适配层](workspaces/arb-ideal-add.cjs)复用参数解析、普通依赖编辑及 realpath 缓存。按原顺序同步加入已命名约束，异步请求按完成顺序发布，单个失败保留已经完成的请求。这里由调用方提供清单读取器。
- [384 组直接比较、7 组协议拒绝](scripts/js/arb-ideal-add.cjs)在公开构树的请求阶段对等注入内存清单，覆盖已命名约束、链接链、归档、慢标签以及 72 组失败。累计 43 份原测、93 份补充、131 次导入、4 份切换加载器复测通过。[9 条定理](Vnpm/Proofs/ApiArbIdealAdd.lean)含与 CLI 延迟选择、路径及标签版本的对应，传递公理检查通过。

### P11.12d.4c.2a 文件打包拒绝流的收尾

- [对照](scripts/js/pack-file.cjs)保留原来返回时的完整日志、错误与文件树比较。串行和默认线程池各 32 对拒绝测试均在重置共享目录前额外等待事件循环空闲，检查没有延迟日志、目录模式和内容仍满足原约束。每次新增 128 条原始观察。完整文件套件四次通过，一次重建期间的启动失败见[记录](docs/UPSTREAM.md)。

### P11.12d.9d.11d.1 隐藏锁文件的循环链接夹具

- [夹具枚举](scripts/js/fixture-paths.cjs)对指定断链验证目标缺失，保留正常链接和深度边界断言。[隐藏锁对照](scripts/js/arb-hidden-lock.cjs)通过物理父路径设置时间与读取文件，逐项比较原有逻辑名称、模式、时间、inode、内容、链接及目录名，另核对前后完整路径表和 248 项展开数。九轮 168 对直接比较和 6 组协议拒绝通过，独立重复 2,048 轮，见[原始问题](docs/UPSTREAM.md)。

### P11.12d.9d.28l 依赖者排队与已有报告

- [决策](Vnpm/Api/ArbIdealReport.lean)和 [CLI 共用的提示](Vnpm/Audit/RepairMessages.lean)处理既有报告、发布时间、捆绑、外部链接、不可用建议和明确请求的版本更新。[适配层](workspaces/arb-ideal-report.cjs)复用依赖者队列与新增依赖，按引用对更改过的所有者去重后刷新。该步骤只消费已给出的内存数据，不产生报告。
- [258 组比较、7 组协议拒绝](scripts/js/arb-ideal-report.cjs)观察日志、所有者身份、变更次序、重复引用和无效日期异常。累计 43 份原测、94 份补充、131 次导入及 4 份切换加载器复测通过。[7 条定理](Vnpm/Proofs/ApiArbIdealReport.lean)覆盖更新的充要条件、分支短路与建议版本的对应，传递公理检查通过。

### P11.12d.9d.28m 合并根与工作区用户请求

- [规则](Vnpm/Api/ArbIdealRequests.lean)与[请求流程](workspaces/arb-ideal-requests.cjs)接通工作区选择、指定更新、已有报告、删除、新增、按需刷新和队列。删除保留独立记录，同名新增在刷新后按实际边引用去重。工作区和根共享解析结果，每棵树只登记属于自己的新增请求。
- [448 组比较与 6 组协议拒绝](scripts/js/arb-ideal-requests.cjs)包括 336 组成功、96 组中途失败和 16 组构造拒绝。累计 43 份原测、95 份补充、131 次导入、4 份切换加载器复测通过。[8 条定理](Vnpm/Proofs/ApiArbIdealRequests.lean)覆盖短路、CLI 本地编辑和无工作区映射时的根选择，传递公理检查通过。

### P11.12d.9d.28n 理想树并发任务

- [规则](Vnpm/Api/ArbIdealTasks.lean)按可用并行度保留一个名额，队列非空时至少发起一项，按失败、活动数和剩余项决定下一步。[执行层](workspaces/arb-ideal-tasks.cjs)只用于返回 Promise 的内部任务，按输入次序交付结果，保留首次拒绝值和既有任务继续释放槽位的时序。微任务调度依赖 Node。
- [1,515 组比较及 9 组拒绝](scripts/js/arb-ideal-tasks.cjs)直接对照原依赖，包括逐次完成、倒序和同批完成。累计 43 份原测、96 份补充、131 次导入及 4 份切换加载器复测通过。[8 条定理](Vnpm/Proofs/ApiArbIdealTasks.lean)覆盖初始宽度、补充名额上界、结束和拒绝分支，传递公理检查通过。

### P11.12d.9d.28o 早期锁文件元数据补全

- [规则](Vnpm/Api/ArbIdealInflate.lean)复用 CLI 的锁版本、提示和计时标签。[适配层](workspaces/arb-ideal-inflate.cjs)依次排除根和非安装位置，按并发上限读取清单，按任务记录错误并保留旧节点，再重算标记。显式配置和隐藏锁不提升原始版本号。清单由调用方提供。
- [768 组比较与 8 组拒绝](scripts/js/arb-ideal-inflate.cjs)核对筛选、选择来源、提示、属性写入、计时、跟踪及失败。首轮 TAP 缺少选择文件路径的分支，新增真实 Node 和隐藏锁断言后累计 43 份原测、97 份补充、131 次导入及 4 份切换加载器复测通过。[10 条定理](Vnpm/Proofs/ApiArbIdealInflate.lean)含来源选择、补全条件和提示与 CLI 的一致性，传递公理检查通过。

### P11.12d.9d.28p 单条依赖边的清单读取与缓存

- [规则](Vnpm/Api/ArbIdealManifest.lean)复用 CLI 与打包接口的来源判断和错误消息。[读取流程](workspaces/arb-ideal-manifest.cjs)先检查请求所属项目，组装配置后应用锁文件，再按实际请求键查询缓存。仅成功完成的读取进入缓存，失败及未完成调用保持独立。这里使用注入的清单读取器。
- [1,024 组比较、8 组拒绝](scripts/js/arb-ideal-manifest.cjs)对照原版进入放置前的锁选择、重复查询、别名、读取失败和本地归档。累计 43 份原测、98 份补充、131 次导入及 4 份切换加载器复测通过。[7 条定理](Vnpm/Proofs/ApiArbIdealManifest.lean)含与打包接口的对应、短路及错误性质，传递公理检查通过。

### P11.12d.9d.28q 候选节点、目录与加载失败

- [决策](Vnpm/Api/ArbIdealCandidate.lean)复用解析器的项目内相对目录判断。[节点构造](workspaces/arb-ideal-candidate.cjs)按请求来源处理目录直连、传递依赖的路径重算、工作区复用、扩展和缺少版本的清单。保留失败节点、错误对象及其 requiredBy，区分清单读取与协议失败。
- [512 组比较与 7 组拒绝](scripts/js/arb-ideal-candidate.cjs)在原版公开建树过程中观察放置前的真实父子关系、链接目标、包、错误和文件。累计 43 份原测、99 份补充、131 次导入及 4 份加载器复测通过。[10 条定理](Vnpm/Proofs/ApiArbIdealCandidate.lean)覆盖线上规则、短路顺序和解析器缺版本错误一致性。递归选取与同级依赖仍待接入。

### P11.12d.9d.28r 虚拟根、主约束与同级约束

- [选取规则](Vnpm/Api/ArbIdealEdge.lean)和[边解析](workspaces/arb-ideal-edge.cjs)按来源缓存虚拟根并映射链接目标，区分请求顺序与放置排序。先插入主候选，再按实时有效性尝试同级约束，必要时重新挂回主候选；记录请求来源和必需集合，全局顶层停止递归。
- [512 组比较与 7 组拒绝](scripts/js/arb-ideal-edge.cjs)在[临时原版首次放置处](scripts/js/arb-ideal-context.cjs)取图，比较候选、包、节点身份、错误、边和读取顺序。本步用单一同级请求回调隔离递归。累计 43 份原测、100 份补充、131 次导入及 4 份加载器复测通过。[11 条定理](Vnpm/Proofs/ApiArbIdealEdge.lean)覆盖线上决策、跳过读取和两条请求的必需性与解析器一致。

### P11.12d.9d.28s 递归同级依赖、替换与冲突报告

- [决策](Vnpm/Api/ArbIdealPeers.lean)和[递归](workspaces/arb-ideal-peers.cjs)按名称处理未满足同级边，递归返回后重查实际父节点与目标。可选边先查实际提供者；已有冲突目标先在独立环境试算能否替换。区分允许冲突、记录冲突、停止、抛错，保留 ERESOLVE 的解释内容与读取顺序。
- [768 组比较与 8 组拒绝](scripts/js/arb-ideal-peers.cjs)对照原版首次放置前的递归图和说明；[补测](scripts/js/tap-arb-ideal-peers.cjs)检查脱离、失败节点、替换、二次有效性与身份。累计 43 份原测、101 份补充、131 次导入及 4 份加载器复测通过。[10 条定理](Vnpm/Proofs/ApiArbIdealPeers.lean)含抛错充要条件、短路与解析器容忍规则一致。

### P11.12d.9d.28t 放置结果、重新入队与预取

- [规则](Vnpm/Api/ArbIdealPlacement.lean)与[解析器](Vnpm/Resolver/Ideal.lean)按替换、保存和显式变更决定是否重访。[放置流程](workspaces/arb-ideal-placement.cjs)处理实际 PlaceDep 子树，跟踪已放置的失败节点、需重评的依赖和链接。预取失败留给正式解析重试，内部协议错误直接上抛。
- [512 组比较、7 组拒绝](scripts/js/arb-ideal-placement.cjs)从双方各自建树开始，到根处理结束，覆盖四种安装策略、替换、同级组及失败；[补测](scripts/js/tap-arb-ideal-placement.cjs)检查重新入队、共享子树、调试错误和缓存。累计 43 份原测、102 份补充、131 次导入和 4 份加载器复测通过。[8 条定理](Vnpm/Proofs/ApiArbIdealPlacement.lean)含重访策略对应、替换入队与无变更保持。

### P11.12d.9d.28u 链接目标、重访与覆盖项

- [规则](Vnpm/Api/ArbIdealLinks.lean)与[链接遍历](workspaces/arb-ideal-links.cjs)先移出当前项，再按实际根、目标归属、follow、父目录和访问状态决定是否跟踪与入队。对入队目标先传播覆盖项，处理期间新增的链接也在本轮访问。
- [512 组比较、7 组拒绝](scripts/js/arb-ideal-links.cjs)覆盖真实建树计时边界、重复引用、错误及读取顺序。初次在原流程退出后才调用候选函数，父跟踪项已结束；改在两侧根处理结束时执行。[补测](scripts/js/tap-arb-ideal-links.cjs)核对中途新增、未放置、传播失败和剩余集合。累计 43 份原测、103 份补充、131 次导入及 4 份加载器复测通过。[8 条定理](Vnpm/Proofs/ApiArbIdealLinks.lean)含单个已放置链接与实际解析器的入队决策一致。

### P11.12d.9d.28v 遍历完整依赖队列

- [规则](Vnpm/Api/ArbIdealBuild.lean)和[执行循环](workspaces/arb-ideal-build.cjs)按访问状态、根身份、完整树选项和内嵌依赖决定处理范围。串联候选、递归同级组、放置、预取与链接，按顺序完成计时和跟踪。归档展开、临时目录与清单读取通过注入的 I/O 接口执行，公开入口和实际传输尚待接入。
- [512 对比较与 7 组拒绝](scripts/js/arb-ideal-build.cjs)从初始化运行至队列结束，448 对完整到达结束事件、64 对发生匹配的冲突；比较图、锁、回调、读取、事件及磁盘。[补测](scripts/js/tap-arb-ideal-build.cjs)核对内嵌依赖的来源、选项、重新加载和异常清理。累计 43 份原测、104 份补充、131 次导入及 4 份加载器复测通过。[9 条定理](Vnpm/Proofs/ApiArbIdealBuild.lean)含非空有效队列取出的节点对应待处理且尚未访问的在树节点。

### P11.12d.4f.1a 打包入口的回环连接生命周期复验

- [本地服务](scripts/js/archive-http.cjs)向[打包入口测试](scripts/js/pack-entry.cjs)提供自身的连接事件。保留原始输出、脚本和请求断言，新增 7 组选项、264 次请求的来源记录、自然关闭和逐路径数量检查。详见[两次复验和旧日志](docs/UPSTREAM.md#打包入口按组选项观察空闲连接)。

### P11.12d.9d.28w.1 清单读取共用测试环境

- [Arborist 隔离测试](scripts/api_arb_tap.py)额外准备子进程、归档和证明材料夹具，前后核对运行库摘要。首轮加入共用打包测试后四项覆盖为 99.91% / 99.91% / 99.86% / 99.91%（语句、分支、函数、行）。[补测](scripts/js/tap-arb-packages.cjs)覆盖目录写盘、模拟 registry、直链和固定 Git 归档。新增断言一度误将内部 base64 摘要直接和完整 SRI 比较，现独立计算 SHA-512、逐项核对摘要和完整字符串。
- 保留 60 文件原测和四份加载器复测。单跑通过 43 份路由原测、112 补测、131 导入，单独统计适配器 165 个文件、14,892 个计数点，四项均 100%。这一步只建立共用环境。

### P11.12d.9d.28w.2 理想树的完整清单读取

- [Lean 入口](Vnpm/Api/ArbIdealFetch.lean)重新解析原始请求与基准目录，按请求方区分五类来源。目录也服从 root 规则。归档取最后一份顶层清单、收集 bin 并保留格式。Git 另走只读清单协议，返回原字段与单独确认的提交地址，保留打包命令的既有字段投影。[七条定理](Vnpm/Proofs/ApiArbIdealFetch.lean)检查授权、拒绝、解析来源、固定版本、归档成功条件及解码失败传播。
- [适配器](workspaces/arb-ideal-fetch.cjs)复用已有传输和内存缓存。[差分](scripts/js/arb-ideal-fetch.cjs)114 对、9 组拒绝，比较字段、引用、格式符号、错误、日志与项目文件。新增离线断言最初混淆 Error.name 和构造函数名，现分别检查两项及 ENOTCACHED。Git 使用临时仓库，托管归档用本地模拟响应。[TAP](scripts/js/tap-arb-ideal-fetch.cjs)通过 43 份原测、113 补测、166 文件 14,978 计数点，打包、包比较、执行三组另过 12、17、26 文件。
- 当前针对建树默认 normalize 读取；fullReadJson 的 prepare 语义、损坏包诊断和真实远程服务未验。未接公开建树入口。

### P11.12d.9d.28w.3 解包和临时目录

- [Lean 入口](Vnpm/Api/ArbIdealExtract.lean)校验缓存路径、临时前缀和掩码，重新测量进程收到的归档。[运行时](Vnpm/Runtime/ApiIdealExtract.lean)在对应的空私有目录使用既有解包器，复用上一阶段的清单和 bin 发现。[回调](workspaces/arb-ideal-extract.cjs)按目录身份检查一次性访问和清理，不调度包脚本。[六条定理](Vnpm/Proofs/ApiArbIdealExtract.lean)覆盖前缀、路径后缀、权限上界、原始字节与给定声明的匹配，另检查共享的清单内容定理。信任文件系统检查与操作间无并发替换、系统权限和摘要接口。
- [83 对差分与 16 组边界检查](scripts/js/arb-ideal-extract.cjs)比较 tar/tgz、字节、权限、忽略文件、清理和回调失败。原始临时路径写入单独日志，只对随机六位验证格式，比较父路径及前缀。首轮第 4 对发现子目录忽略指定 umask，新增第 83 对发现 directories.bin 缺可执行位，均修复并重跑；补测加入五种来源和目录身份变化。43 原测、114 补测、167 文件 15,071 计数点通过。这里只为建树检查依赖，完整 reify 生命周期待接。

### P11.12d.9d.28x 公开 buildIdealTree

- [开发包](workspaces/arborist/package.json)支持目录入口，[构造器](workspaces/arborist/lib/arborist/index.js)保存各实例独立的建树状态。[Lean 调度](Vnpm/Api/ArbIdealEntry.lean)在有缓存时跳过设置；新树执行初始化、扩展、旧锁补全、用户请求、建树、标志、可选失败和收尾。[八条定理](Vnpm/Proofs/ApiArbIdealEntry.lean)约束各命令实际编码、作用域、唯一性与前序依赖。[宿主](workspaces/arb-ideal-entry.cjs)依次等待结果，在 finally 中结束计时和跟踪器。
- [公开入口差分](scripts/js/arb-ideal-entry.cjs)288 对、6 组拒绝，检查返回的图、显式请求、缓存身份、计时和进度事件、日志、文件和错误。覆盖两种真实同级读取次序。[TAP](scripts/js/tap-arb-ideal-entry.cjs)包含模拟 registry 的 complete 构建，检查内嵌依赖和临时目录。43 份路由原测、115 补测、168 个适配器文件 15,140 计数点通过。读取次序、首轮夹具与并行阶段复验见[记录](docs/UPSTREAM.md)。
- 公开 prune 需要 reify；原 test/arborist/build-ideal-tree.js 也有 5 处 reify，待该方法实装后整体路由。

### P11.12d.9d.28y 原测实调建树

- [路由](scripts/js/api-tap.cjs)增加 get-workspace-nodes、patched-dependencies-resolve 和 arborist/package-extensions 原文件。包扩展测试使用的模拟注册表也导入同一构造器。拒绝从参考仓库的 lib 回退，并核对导出身份。
- [逐进程检查](scripts/api_arb_tap.py)核实 get-workspace-nodes 的 4 次工作区调用、补丁和扩展两份原测的 14、10 次建树。累计 46 份原测、115 份补充、136 次导入、4,837 份摘要、168 个文件的 15,140 个计数点和 4 份使用 vnpm 树的重复原测通过。参考实现的 60 份文件单独计。

### P11.12d.9d.29a 重建范围与生命周期顺序

- [Lean 计划](Vnpm/Api/ArbRebuildScope.lean)和[宿主执行](workspaces/arb-rebuild-scope.cjs)实现 rebuild 的工作区范围、存储链接后置、本地链接目标去重、严格预检顺序及普通依赖与链接两批事件。保留迭代器、对象身份和前后阶段独立的选项读取。[9 条定理](Vnpm/Proofs/ApiArbRebuildScope.lean)覆盖分支、存储链接短路、与 CLI 包分类及脚本顺序一致、prepare 位置与事件不重复。
- [差分](scripts/js/arb-rebuild-scope.cjs)借原实现对移除清单的逐节点检查观察分组，523 对和 6 组拒绝通过。首轮在初始化后发现缺 install、postinstall 空队列，修正创建逻辑后保留断言重跑。[补充测试](scripts/js/tap-arb-rebuild-scope.cjs)覆盖执行中选项变动、预检失败等。累计 46 份原测、116 份补充、169 文件 15,259 个计数点和 4 份重复原测通过。执行操作仍由内部接口提供，待收集、策略、链接和运行实现后再接入公开方法。

### P11.12d.9d.29b 收集重建候选包

- [Lean](Vnpm/Api/ArbRebuildSet.lean)和[收集器](workspaces/arb-rebuild-set.cjs)处理本次已见对象、逻辑与目标路径移除标记、旧锁文件元数据、补读期间的预留与二次检查、原生构建描述文件探测及默认命令。随包子树按后序访问、按身份防环，全部任务结算后按提交顺序传播首个异常，复用理想树比较器排序。
- [10 条定理](Vnpm/Proofs/ApiArbRebuildSet.lean)涵盖短路、禁止二次补读、原生探测与 CLI 一致及候选条件。[1,310 对和 6 组拒绝](scripts/js/arb-rebuild-set.cjs)在原版队列结束时观察排序、引用、清单和文件，未执行命令。[补测](scripts/js/tap-arb-rebuild-set.cjs)检查提前结束、错误顺序和循环子图。累计 46 份原测、117 份补充、170 文件 15,403 个计数点、4 份重复原测通过。全局 bin 检查尚由宿主回调提供。

### P11.12d.9d.29c 重建策略与队列

- [规则](Vnpm/Api/ArbRebuildQueue.lean)和[执行器](workspaces/arb-rebuild-queue.cjs)区分审阅策略与实际执行许可，覆盖项目根、工作区、存储链接、随包路径、准备阶段和目标包身份。严格模式与 [CLI](Vnpm/CLI/BuildLog.lean)共用提示排版。[11 条定理](Vnpm/Proofs/ApiArbRebuildQueue.lean)检查选项、跳过规则、随包路径短路、bin 入队独立性、事件列表及错误协议。
- [6,504 对差分和 8 组拒绝](scripts/js/arb-rebuild-queue.cjs)在原实现执行前的移除检查处记录实选路径，覆盖执行与审阅策略不同、重复来源和本地绝对路径。[补充断言](scripts/js/tap-arb-rebuild-queue.cjs)核对队列对象身份及来源提示。累计 46 份原测、118 份补充、171 文件 15,539 个计数点和 4 份重复原测通过。

### P11.12d.9d.29d.1 全局命令冲突预检

- [Lean 规则](Vnpm/Api/ArbBinCheck.lean)与 [Linux 预检](workspaces/arb-bin-check.cjs)实现可变 bin 的规范化、本地与全局目录、作用域别名、仅全局顶层且未强制才检查的规则。只读目标，对现有普通文件、目录、同名前缀的其他包等返回含路径的 EEXIST。
- [8 条定理](Vnpm/Proofs/ApiArbBinCheck.lean)覆盖短路、冲突、有效键关联的输入和空集删除条件。[2,432 对、7 组拒绝](scripts/js/arb-bin-check.cjs)与原公开符号方法核对，包含清单变更、异常、自有链接及文件状态。[TAP](scripts/js/tap-arb-bin-check.cjs)累计 46 份原测、119 份补充、172 文件 15,638 个计数点和 4 份重复原测通过。第一次清单检查发现下一步的独立草稿尚未接入构建，移出本阶段后按原检查复验 1,153 模块、47,000 条内核声明、3,656 个项目命题。Windows shim 留在跨平台阶段。

### P11.12d.9d.29d.2 可执行文件首行与权限

- [命令文件计划](Vnpm/Api/ArbBinFile.lean)复用 CLI 的可执行权限、首行检测和修复。[Linux 适配](workspaces/arb-bin-file.cjs)经已打开的父目录描述符检查普通文件、限制 64 MiB、拒绝多重硬链接及特殊权限，按物理文件路径串行处理，必要时在同一目录写入并替换。未改动首行的文件只在确有需要时调整权限。目录条目只允许创建链接，不读写其内容。并发移动父目录和最后检查后的替换仍需调用方排除。
- [8 条定理](Vnpm/Proofs/ApiArbBinFile.lean)包括路径、元数据拒绝、字节头长度与逐字节无截断、权限界限和二进制修复条件。[210 对、17 组拒绝](scripts/js/arb-bin-file.cjs)覆盖 10 种模式、2,048 字节边界、非 UTF-8、重复调用的字节和 inode 关系。[补测](scripts/js/tap-arb-bin-file.cjs)核对共享文件、打开后改变、重命名失败与暂存清理。累计 46 份原测、120 份补充、173 文件 15,769 个计数点及 4 份重复原测通过。

### P11.12d.9d.29d.3 Linux 命令链接

- [决策](Vnpm/Api/ArbBinLinks.lean)与[文件操作](workspaces/arb-bin-links.cjs)处理顶层、本地和全局安装、先占用再检查源、目标相同时保持原状、按深度与 ICU 顺序处理冲突。工作区用逻辑路径创建相对链接，源文件须与实目标一致；断链视为缺失。替换仅限普通文件和链接，拒绝移除目录、改变的工作区链接和未获准的源文件。Windows shim、瞬时锁重试和特殊权限环境未验证。
- [9 条定理](Vnpm/Proofs/ApiArbBinLinks.lean)涵盖首个候选与 CLI 的对应、先占后排除、原链接和冲突。[984 对差分及 5 组拒绝](scripts/js/arb-bin-links.cjs)核对原版 rebuild 或 bin-links 的文件模式、内容、相对链接、时序和竞争返回值。[补测](scripts/js/tap-arb-bin-links.cjs)含失败清理。累计 46 份原测、121 份补充、174 文件 15,931 个计数点和 4 份重复原测通过。

### P11.12d.9d.29e 可选失败与路径登记

- [Reifier](workspaces/arborist/lib/arborist/reify.js)接入两个符号方法与独立状态。[失败路径](workspaces/arb-reify-failure.cjs)先求可选闭包再停用节点并按次序登记包与命令路径，保留必需依赖和补丁错误的对象。这里只登记，不执行移动或清理。[Lean 规则](Vnpm/Api/ArbReifyFailure.lean)与 CLI 共用补丁错误前缀及退役动作文字。
- [8 条定理](Vnpm/Proofs/ApiArbReifyFailure.lean)涵盖短路、可选失败分流、任意补丁错误后缀、退役和记录。[2,608 对差分与 6 组拒绝](scripts/js/arb-reify-failure.cjs)覆盖环、共享依赖、访问顺序、失败身份、标记和活动集合。[补测](scripts/js/tap-arb-reify-failure.cjs)核实路径映射和跨实例隔离。累计 46 份原测、122 份补充、176 文件 15,992 个计数点及 4 份重复原测通过。公开 reify 待后续阶段。

### P11.12d.9d.29f 重建脚本与结果

- [运行器](workspaces/arb-rebuild-script.cjs)使用[Lean 判定](Vnpm/Api/ArbRebuildScript.lean)、现有受限并发队列及进程接口，保留目标包引用、事件、环境、命令和输出。链接到存储区的节点只在物理目标执行。CLI 和 API 共用[四个环境字段](Vnpm/Lifecycle/Build.lean)。
- [8 条定理](Vnpm/Proofs/ApiArbRebuildScript.lean)覆盖跳过短路、前台单槽、环境后缀与 devOptional 条件。[208 对差分与 6 组拒绝](scripts/js/arb-rebuild-script.cjs)使用隔离目录中的自写脚本，比较输入事件、计时、日志、结果、错误与文件。[补测](scripts/js/tap-arb-rebuild-script.cjs)检查前台顺序、可选失败及无参数结果。46 份上游文件、123 份补测与 4 份树消费复跑通过。进程调度与文件写入仍属宿主假设。

### P11.12d.9d.29g 公开重建入口

- [Builder](workspaces/arborist/lib/arborist/rebuild.js)把默认实际树加载、工作区筛选、显式节点、许可审阅、脚本和命令链接接到同一个 Arborist 实例。复用队列与旧锁判定，独立实例不共享这两项。没有替换上游包或调用其实现。
- [224 组项目差分](scripts/js/arb-rebuild-entry.cjs)逐项核对真实文件内容、权限、链接文本、树和包引用、重复调用、失败与计时。目录分别创建，排除 inode 编号与修改时刻。[补测](scripts/js/tap-arb-rebuild-entry.cjs)错误码草稿经上游 test/arborist/rebuild.js:644 和原版执行核实为 ESTRICTALLOWSCRIPTS，补入整段消息。46 份上游文件、124 份补测、178 个适配文件四项全覆盖及 4 份树消费复跑通过。依赖 reify 的上游重建测试文件尚未计入。

### P11.12d.9d.30a 链接布局的依赖图

- [图投影](workspaces/arb-isolated-graph.cjs)保留可循环代理、旧实例缓存、声明过滤、外部和本地包、legacy peer 补选、可选元数据、包来源与工作区归属。[规则](Vnpm/Api/ArbIsolatedGraph.lean)复用 [CLI](Vnpm/Install/Isolated/Graph.lean) 的声明分组与依赖顺序，区分创建次序与存储键遍历次序。
- [15 条定理](Vnpm/Proofs/ApiArbIsolatedGraph.lean)覆盖判定短路、与 keepEdge 对应及分组顺序。[3,072 对和 6 组拒绝](scripts/js/arb-isolated-graph.cjs)比较首次返回、异步完成与重复调用的标识关系、字段、异常和观察轨迹。首轮覆盖检查发现遗漏 dev 和 peer 省略回调，[补测](scripts/js/tap-arb-isolated-graph.cjs)加入直接和传递依赖并存的四种筛选，复验 46 份上游文件、125 份补测、179 个适配文件四项全覆盖和 4 份树消费复跑通过。

### P11.12d.9d.30b 存储键和引用校验

- [存储键](Vnpm/Install/Isolated/Key.lean)的首次访问、分支路径、UTF-16 排序、补丁后缀和编码用于 CLI 与[工作区](Vnpm/Api/ArbIsolatedKey.lean)。[宿主](workspaces/arb-isolated-key.cjs)按对象身份收集引用，调用 Node 标准库计算 16 字节 SHAKE256。只要求该接口提供符合规范的摘要。
- [12 条定理](Vnpm/Proofs/ApiArbIsolatedKey.lean)覆盖重复访问、深度不足、缺失依赖、叶节点、排序保留、成功输入的访问数、编码拒绝与 CLI 结果。[1,104 对和 12 组拒绝](scripts/js/arb-isolated-key.cjs)对照原版实际存储位置与依赖读取序列，覆盖环、菱形、同值不同对象、空槽、补丁和非 BMP 字符。46 份上游文件、126 份补测、180 个适配文件四项全覆盖和 4 份树消费复跑通过。

### P11.12d.9d.30c 公开链接布局

- [公开类](workspaces/arborist/lib/arborist/isolated-reifier.js)接入 makeIdealGraph 和 createIsolatedTree。[内存树](workspaces/arb-isolated-tree.cjs)处理随包闭包、工作区占位、相同键、双向边、命令列表与可选回边。与 [CLI](Vnpm/Install/Isolated/Layout.lean)共用分组、工作区父位置和来源表达式。构造内存位置不赋予写盘权限。
- [11 条定理](Vnpm/Proofs/ApiArbIsolatedTree.lean)覆盖筛选、短路、分组与两类路径。[396 对和 7 组拒绝](scripts/js/arb-isolated-tree.cjs)对照重复调用、异常、合成环、真实磁盘和理想树路径，联合编号核对两个对象图及链接私有目标。[补测](scripts/js/tap-arb-isolated-tree.cjs)验证缺目标、重键及命令路径。46 份上游文件、127 份补测、182 个适配文件四项全覆盖及 4 份树消费复跑通过。依赖完整安装的 isolated-mode.js 未计入。

### P11.12d.9d.31a 安装树加载与筛选

- [加载与差异计算](workspaces/arb-reify-trees.cjs)接入两个符号方法。只写锁文件、全局、普通安装分别只建理想树、先建理想树再筛实际树、并行启动。筛选保留显式请求、工作区和根边顺序，链接布局使用理想侧筛选。两种 CLI 布局共享 [includeRootDeps](Vnpm/Install/Diff.lean)。
- [11 条定理](Vnpm/Proofs/ApiArbReifyTrees.lean)核对时序、排除条件、短路与 CLI 的根依赖筛选。[960 对和 6 组拒绝](scripts/js/arb-reify-trees.cjs)包含属性访问次序、同步和异步错误、实际 Diff 对象与父子引用。首次覆盖检查缺少不纳入根依赖的分支，[补入](scripts/js/tap-arb-reify-trees.cjs)只选工作区和空名单后 46 份上游文件、128 份补测、183 个适配文件四项全覆盖及 4 份树消费复跑通过。

### P11.12d.9d.31b 链接布局的差异视图和隐藏锁

- [视图](workspaces/arb-reify-linked.cjs)按路径核对现存项与链接实际目标，兼容原树名称查找。隐藏锁只登记物理条目、工作区及存储目录。[解析](Vnpm/Lockfile/Hidden.lean)在读写两侧选最后一个有完整匹配的 .store，取其首个有效 /node_modules/ 边界，兼顾空片段和行终止符。
- [12 条定理](Vnpm/Proofs/ApiArbReifyLinked.lean)覆盖访问短路、实际条目、匹配保留与分隔符。[384 对和 5 组拒绝](scripts/js/arb-reify-linked.cjs)从原版 diff 入参和写出的文件验证视图及嵌套路径。首轮发现两侧构造器日志缺一项，改为各自实际构造 Arborist 后逐项一致。重建 dataProbe 后原有隐藏锁 168 对、6 组拒绝和 73 组数据也通过。46 份上游文件、129 份补测、184 个适配文件四项全覆盖与 4 份树消费复跑通过。

### P11.12d.9d.31c 发布实际树与依赖变更脚本

- [收尾](workspaces/arb-reify-finish.cjs)恢复筛选之外已安装的节点和链接，移除未安装、失活和本树中待清理的节点，按布局保存隐藏锁。仅在变更、允许脚本且保存成功时按顺序执行根包自身声明的依赖钩子，最后等待报告并关闭进度。
- [12 条定理](Vnpm/Proofs/ApiArbReifyFinish.lean)涉及选择短路、分离条件、链接目标以及与 CLI 的事件顺序和禁用语义。[600 对和 6 组拒绝](scripts/js/arb-reify-finish.cjs)对比固定上游进入收尾后的树、异常、文件与事件。tapReifyFinishB 的 46 个原测文件与 130 个补充文件通过，185 个适配文件的 16,961 个计数点全覆盖，4 个树消费文件另测通过。公开 reify 入口仍待接入。

### P11.12d.9d.31d 保存顶层依赖声明与理想锁

- [saveIdealTree](workspaces/arb-reify-save.cjs)按直接入边、显式请求和工作区选择重建声明。[CLI 与 API](Vnpm/Install/Save.lean)共享固定版本判断、别名范围与清单更新。保留未变字节、原缩进和换行，更新时即使 save=false 也可保存锁。JS 负责活对象与文件描述符操作，文件仅接受缺失或单链接普通文件，父目录稳定是当前前提。
- [13 条定理](Vnpm/Proofs/ApiArbReifySave.lean)验证字段同步、版本范围不扩宽条件、更新与锁选项。[488 对和 10 组拒绝](scripts/js/arb-reify-save.cjs)检查保存次序、真实树、文件和异常，另有 253 个预览和 286 个可写 CLI 案例通过。tapReifySaveB 的 46 个原测、131 个补充与 4 个重复树消费文件通过，186 个适配文件共 17,231 个计数点全覆盖。

### P11.12d.9d.31e 浅层包移位与恢复调度

- [调度器](workspaces/arb-reify-retire.cjs)只登记第一层 CHANGE、REMOVE 和相应命令路径，去重后等待全部移动结束，按输入次序报告首错。恢复时保留原错误，严格模式合并已有清理失败和逐条恢复失败，保留原因对象。
- [11 条定理](Vnpm/Proofs/ApiArbReifyRetire.lean)核对 CLI 选择、严格拒绝、原错和聚合明细。[384 对和 8 组拒绝](scripts/js/arb-reify-retire.cjs)比较受控移动回调的顺序、同步异常、逆序完成和重复使用。tapReifyRetireA 通过 46 个原测、132 个补充及 4 个树消费文件，187 个适配文件 17,304 个计数点全覆盖。实际 renamePath 操作单列。

### P11.12d.9d.31f 安装路径移动与重试

- [renamePath](workspaces/arb-reify-path.cjs)使用 Linux 目录描述符逐级打开父目录，操作相对项目根的 node_modules 下两个不重叠的位置。缺失时最多再试一次，目录冲突时清理旧位置后直接重试，保留错误中的原路径。当前要求同一文件系统与稳定项目根，不支持跨设备拷贝和项目外全局 bin 移动。
- [10 条定理](Vnpm/Proofs/ApiArbReifyPath.lean)验证实际路径检查、拒绝同址或祖先覆盖以及重试分支。[219 对和 15 组拒绝](scripts/js/arb-reify-path.cjs)核对目录、常规文件、符号链接、权限、inode 延续、恢复与边界行为。tapReifyPathA 验证 46 个原测、133 个补充和 4 个树消费文件，188 个适配文件的 17,412 个计数点全覆盖。

### P11.12d.9d.31g 创建及恢复稀疏安装目录

- [目录准备](workspaces/arb-reify-sparse.cjs)选择需要写入的非链接叶节点，兄弟节点等待同一父目录的移动完成。只登记实际新建目录和成功移走的障碍物，严格恢复按 UTF-16 长度降序清理新建链接并保留清理错误。
- [10 条定理](Vnpm/Proofs/ApiArbReifySparse.lean)覆盖选择短路、目录分量和链接清理顺序。[256 对、7 组拒绝与 1 组明确差异](scripts/js/arb-reify-sparse.cjs)检查目录、文件和恢复。移动失败时保护未移动原件，详见[复现](docs/UPSTREAM.md#稀疏目录与原版计时复测)。tapReifySparseA 通过 46 个原测、134 个补充和 4 个树消费文件，189 个适配文件共 17,537 个计数点全覆盖。

### P11.12d.9d.31h 本地链接与工作区覆盖

- [链接实现](workspaces/arb-reify-link.cjs)检查 node_modules、保留未声明工作区的纯树链接、选择根覆盖路径或原始记录并追踪新链接，严格模式下先保存原件。显式文件覆盖与 [CLI](Vnpm/Install/Materialize.lean)共享相对路径计算。当前文件操作限 Linux 项目内安装位置，链接目标允许指向外部本地包。
- [12 条定理](Vnpm/Proofs/ApiArbReifyLink.lean)涉及覆盖选择短路、保存策略、路径和 CLI 一致性。[640 对、13 组拒绝](scripts/js/arb-reify-link.cjs)比较原版 reifyNode 的链接分支和随后的清理、旧目录与链接恢复。tapReifyLinkA 通过 46 个原测、135 个补充和 4 个树消费文件，190 个适配文件共 17,653 个计数点全覆盖。

### P11.12d.9d.31i 解包后核对并应用补丁

- [补丁步骤](workspaces/arb-reify-patch.cjs)重新读取项目内文件，对同一份字节核对登记值并应用更改。缺失或不匹配时停止，允许忽略的应用错误在普通布局中输出两条警告并清空登记，链接存储中仍须失败。消息复用 [CLI](Vnpm/Runtime/PatchApply.lean)。
- [11 条定理](Vnpm/Proofs/ApiArbReifyPatch.lean)验证错误传播到可选依赖分支的条件、策略短路与消息。[224 对、7 组拒绝](scripts/js/arb-reify-patch.cjs)从相同的解包后文件开始核对，另通过 164 组 CLI 安装补丁测试。tapReifyPatchA 通过 46 个原测、136 个补充和 4 个树消费文件，191 个适配文件共 17,713 个计数点全覆盖。

### P11.12d.9d.31j 清单、命令与内嵌依赖

- [深度一的内容枚举](workspaces/arb-reify-contents.cjs)保留目录中独立的 node_modules，跟踪声明的内嵌依赖和可选依赖，遇到同名副本时按距离选取。命令文件同时检查普通、cmd 和 ps1 三个候选。[10 条定理](Vnpm/Proofs/ApiArbReifyContents.lean)覆盖声明规范化、目录筛选、路径分量、查找失败、最近位置和返回下标上界。
- [773 对、10 组拒绝、2 组差异](scripts/js/arb-reify-contents.cjs)核对已安装文件、缓存对象和顺序。缺失清单和非对象 JSON 的回调次序差异见[记录](docs/UPSTREAM.md)。适配器 TAP 通过上游 46 个文件、137 个补充文件和 4 个树消费复测文件。

### P11.12d.9d.31k 项目中的归档交付

- [解包与合并](workspaces/arb-reify-extract.cjs)使用现有的临时提取接口，预检完整清单、已有目录和占用的文件，按[清理计划](Vnpm/Api/ArbReifyExtract.lean)区分单一文件与递归目录，保留无关依赖和已创建的目录模式。新文件独占创建。假设项目根稳定，运行期间的外部改写或写入中断仍可能留下部分结果，恢复需结合外层 reify。
- [12 条定理](Vnpm/Proofs/ApiArbReifyExtract.lean)包括目录分离、命令分量、操作数范围、不得递归清空 node_modules、批量拒绝与返回顺序。[100 对、17 组拒绝、2 组差异](scripts/js/arb-reify-extract.cjs)检查本地 tar 和 tgz、权限、缓存及内容。校验错误时保留原包，见[记录](docs/UPSTREAM.md)。适配器 TAP 通过 46 个上游文件、138 个补充文件及 4 个树消费复测文件。

### P11.12d.9d.31l 单个节点的安装

- [reifyNode](workspaces/arb-reify-node.cjs)串联命令检查、目录验证、链接或包来源选择、实际交付、存储节点脚本刷新、补丁与弃用消息。损坏的锁记录会解除父子关系并登记清理。复用隔离图的直接依赖判定，以及理想树的注册表选项与可选依赖失败处理。
- [12 条定理](Vnpm/Proofs/ApiArbReifyNode.lean)覆盖缺失与不可用来源、包名版本回退、有效入边、注册表选项与目录检查。[768 对、7 组拒绝](scripts/js/arb-reify-node.cjs)包括 160 组使用本地归档的调用，其余核对受控交付、错误、事件顺序和对象变化。适配器 TAP 通过 46 个上游文件、139 个补充文件和 4 个树消费复测文件。

### P11.12d.9d.31m 批量解包

- [unpackNewModules](workspaces/arb-reify-unpack.cjs)按差分对象去重，逆兄弟顺序深度优先遍历。只调度 ADD 和 CHANGE 中仍需交付的非根节点，缺失的内嵌包可以补装。等待全部任务结束后按提交顺序传播首错。
- [11 条定理](Vnpm/Proofs/ApiArbReifyUnpack.lean)覆盖目标存在性、短路读取、已解包和缺少成员的判断，并在 CLI 的已交付清单视图下证明过滤次序与 [BundlePayload.actions](Vnpm/Install/BundlePayload.lean) 一致。[768 对和 6 组拒绝](scripts/js/arb-reify-unpack.cjs)包括回边、遍历中插入与逆序失败。适配器 TAP 通过 46 个上游文件、140 个补充文件及 4 个树消费复测文件，含 15001 层显式栈用例。

### P11.12d.9d.31n 按深度加载内嵌包

- [loadBundlesAndUpdateTrees](workspaces/arb-reify-bundles.cjs)按层重查仍在树中的节点，调用 loadActual 转接有效载荷并登记缺少的成员。限并发队列新增延迟拒绝，理想树保留立即拒绝。复用[依赖闭包](workspaces/arb-walk.cjs)中经 Lean 重放的外部入边过滤，保留仍有外部使用者的包，只对剩余节点标记清理并重算差分。
- [12 条定理](Vnpm/Proofs/ApiArbReifyBundles.lean)涉及选择、层间切换、CLI 包声明、扫描收敛、已保留对象与延迟拒绝。[1812 对、6 组拒绝](scripts/js/arb-reify-bundles.cjs)含 32 次实际目录转接、1024 组受控图与 756 组队列测试。文件系统次序见[记录](docs/UPSTREAM.md)。另复测 gather、optional、place-prune、ideal-tasks、ideal-build、reify-unpack。适配器 TAP 通过 46 个上游文件、141 个补充文件及 4 个树消费复测文件。

### P11.12d.9d.31o 恢复未变更子包与失败回滚

- [moveBackRetiredUnchanged](workspaces/arb-reify-restore.cjs)按清单移动子包内容和命令入口，重建链接，跳过已由内嵌包提供的成员。只接受两端项目内的包位置，保留目录层级和移动记录。严格模式下回滚汇总恢复错误及原始原因，正常回滚后恢复原父目录。
- [11 条定理](Vnpm/Proofs/ApiArbReifyRestore.lean)涵盖选择顺序、CLI 保留条件、路径后缀唯一性与反向映射。[448 对、14 组拒绝](scripts/js/arb-reify-restore.cjs)核对实际目录、文件内容、权限、inode 延续、计时和错误。另复测 rebuild-set、reify-retire、reify-sparse、reify-unpack、reify-bundles。适配器 TAP 通过 46 个上游文件、142 个补充文件及 4 个树消费复测文件。

### P11.12d.9d.31p 安装后重建顺序

- [build](workspaces/arb-reify-build.cjs)先筛同层的新增与变更，再按子先父后的顺序收集非项目根。以差分对象区分共享节点和环，在末尾追加项目直接管理的未变更链接，调用实际 rebuild 并处理可选失败。
- [11 条定理](Vnpm/Proofs/ApiArbReifyBuild.lean)验证动作选择、属性短路与 CLI 的 managed、retained 一致。[528 对、6 组拒绝](scripts/js/arb-reify-build.cjs)含 16 组仅在本地链接命令的实际重建，另复测 reify-unpack、rebuild-entry。适配器 TAP 通过 46 个上游文件、143 个补充文件及 4 个树消费复测文件，含 15001 层非递归遍历。

### P11.12d.9d.31q 安装后的暂存清理

- [removeTrash](workspaces/arb-reify-trash.cjs)根据登记的移动和项目相对路径区分包与命令入口。通过已打开的父目录移除，等待所有操作完成后一次报告警告，保持原错误顺序和项目路径。只允许对包槽递归操作，异常的命令目录保留，见[差异与计时记录](docs/UPSTREAM.md)。
- [9 条定理](Vnpm/Proofs/ApiArbReifyTrash.lean)验证授权、同一父目录、路径分量、递归与单文件的充要条件。[128 对、26 组保护](scripts/js/arb-reify-trash.cjs)核对清理两遍、替换内容、链接目标及失败日志。另复测 reify-failure、reify-path、reify-retire。适配器 TAP 通过 46 个上游文件、144 个补充文件及 4 个树消费复测文件。

### P11.12d.9d.31r 工作区与旧安装清理

- [sweep](workspaces/arb-reify-sweep.cjs)按树中作用域包、显式链接和命令名整理保留集合。复用 [CLI 条件](Vnpm/Install/Isolated/Sweep.lean)判断项目内链接、包目录与命令入口。按工作区过滤，覆盖卸载最后一个包，整项目切换布局时清理旧 .store。目录链接不作为遍历入口，空作用域只用 rmdir。
- [15 条定理](Vnpm/Proofs/ApiArbReifySweep.lean)覆盖只读模式、工作区范围、保留对象、悬空命令与外部链接。[288 对、12 组拒绝](scripts/js/arb-reify-sweep.cjs)在原版 reify 入口替换无关步骤，对比真实文件树和日志。另复测 reify-trash、reify-linked。适配器 TAP 通过 46 个上游文件、145 个补充文件及 4 个树消费复测文件。

### P11.12d.9d.31r.1 稀疏建树后清理被移动的非目录

- 从[稀疏建树](workspaces/arb-reify-sparse.cjs)到[清理](workspaces/arb-reify-trash.cjs)补充成功路径。移动成功后才登记非目录，下次退役重新建立表，移除时只允许同一父目录的隐藏暂存名，禁止递归移除。失败示例见[记录](docs/UPSTREAM.md)。
- [新增 3 条定理](Vnpm/Proofs/ApiArbReifyTrash.lean)及[8 组联测](scripts/js/arb-reify-trash.cjs)，累计 136 对、26 组保护。另复测 reify-sparse、reify-retire、reify-sweep。TAP 复测 46 个上游文件、145 个补充文件及 4 个树消费文件，包括移走旧文件后同名目录出现的情形。

### P11.12d.9d.31s 安装步骤与回滚边界

- [安装调度](workspaces/arb-reify-packages.cjs)先清空本次链接和内嵌记录，区分预演、仅更新锁文件和普通安装。逐步等待执行和检查中断，按阶段选择恢复入口。完成文件清理后不再尝试回滚。报告步骤通过回调接入，公开 reify 入口另测。
- [12 条定理](Vnpm/Proofs/ApiArbReifyPackages.lean)覆盖顺序表中动作无重复、撤销方法、清理为终点以及预演优先。[520 对、6 组拒绝](scripts/js/arb-reify-packages.cjs)含 448 组调度与 72 组实际目录的三层回滚。中断使用独立事件对象，核对原始错误与监听器。另复测 reify-restore、reify-trash、reify-build、signals。适配器 TAP 通过 46 个上游文件、146 个补充文件及 4 个树消费复测文件。

### P11.12d.9d.31t 安装清单与依赖统计

- [清单](workspaces/arb-report-inventory.cjs)按节点当前状态、工作区和 omit 集合筛选，沿用 CLI 版本去重。按独立标志统计交叠关系，保留根计数、条目顺序和对象身份。[报告类](workspaces/arborist/lib/audit-report.js)先实现本地清单与序列化，装载另测。
- [10 条定理](Vnpm/Proofs/ApiArbReportInventory.lean)涵盖普通图与 CLI 的一致性、离线短路和版本集合。[385 对、8 组拒绝](scripts/js/arb-report-inventory.cjs)核对可变集合、属性读取、数值与字符串版本差别、排序和连续序列化。适配器 TAP 通过 46 个上游文件、147 个补充文件及 4 个树消费复测文件。

### P11.12d.9d.31u 组合安装入口与逻辑树切换

- [入口](workspaces/arb-reify-entry.cjs)贯通加载、差分、安装、清理、保存和收尾。linked 布局暂存逻辑树，差分、落盘或清理失败仍切回逻辑树。全局仅写锁文件的错误由[命令](Vnpm/Install/Command.lean)、独立驱动与库共用。通过参数传入报告装载接口，公开方法与真实项目另测。
- [11 条定理](Vnpm/Proofs/ApiArbReifyEntry.lean)覆盖策略、冲突与只读模式。[288 对、6 组拒绝](scripts/js/arb-reify-entry.cjs)逐阶段核对时间事件、跟踪器、报告与操作顺序，见[初始化记录](docs/UPSTREAM.md)。另测独立 reify/prune 1094 组一致、64 组缺少差分与 16 组文件保护。TAP 通过 46 个上游文件、148 个补充文件及 4 个树消费复测文件。

### P11.12d.9d.31v 报告装载与清单请求

- [装载步骤](workspaces/arb-report-request.cjs)复用前一步的筛选，禁用、离线、仅根节点或空清单时不发请求。参数由既有注册表接口接收，保留原错误、计时和初始化回调。非空报告明细另测。
- [9 条定理](Vnpm/Proofs/ApiArbReportRequest.lean)验证固定路径与参数，并证明存在根节点时与 CLI 请求条件一致。[576 对、6 组拒绝](scripts/js/arb-report-request.cjs)在两端注入相同的内存接口，核对参数、调用次数、日志和错误。复测 report-inventory 与 reify-entry。TAP 通过 46 个上游文件、149 个补充文件及 4 个树消费复测文件。

### P11.12d.9d.31w 报告条目、版本顺序和双向关联

- [条目](workspaces/arborist/lib/vuln.js)按对象身份更新来源和影响集合，增删条目后重新选取最高等级并清空范围缓存。复用 CLI 的规格与版本范围逻辑，简化后原地更新同一版本数组。循环引用遇到相同对象即停止传播，见[11 条定理](Vnpm/Proofs/ApiArbReportItem.lean)中的短路、值语义、版本排列与错误顺序。
- [2,187 对及 8 组拒绝](scripts/js/arb-report-item.cjs)核对循环、别名、构建后缀、无效输入与重复序列化。另复测清单、请求、构造器、安装入口。TAP 通过 47 个上游文件、150 个补充文件及 4 个树消费复测文件。构造顺序修复和计时差异见[记录](docs/UPSTREAM.md)。

### P11.12d.9d.31x 顶层版本建议与发布时间窗口

- [版本选择](workspaces/arb-report-choice.cjs)与打包共用 Lean 选择器和原对象更新，按常规、强制和带时间窗口的规则分别求解，保留原日期引用。[11 条定理](Vnpm/Proofs/ApiArbReportChoice.lean)覆盖短路、失败、强制选择和 CLI 窗口判断。
- [1,760 对、8 组拒绝](scripts/js/arb-report-choice.cjs)覆盖其他来源、别名、发布时间与缺失时间数据。清单请求 576 对、条目 2,187 对和打包版本选择 1,148 对复测通过。TAP 通过 47 个上游文件、151 个补充文件及 4 个树消费复测文件。覆盖率与独立计时记录见[上游地图](docs/UPSTREAM.md)。

### P11.12d.9d.31y 依赖图的按层计算与收尾

- [报告组装](workspaces/arb-report-graph.cjs)按输入次序建立集合，按异步返回顺序追加间接项。同一名称和范围只展开一次，过滤后统一建立双向关系。[11 条定理](Vnpm/Proofs/ApiArbReportGraph.lean)证明过滤短路、同一位置只展开一次、与 CLI 顶层判断和保留条件一致。
- [390 对、7 组拒绝](scripts/js/arb-report-graph.cjs)覆盖循环、重名包、遗漏、重复范围和两阶段失败，复测前述条目、请求、版本建议和理想树的报告入口。TAP 通过 47 个上游文件、152 个补充文件及 4 个树消费复测文件。见[分支记录](docs/UPSTREAM.md)。

### P11.12d.9d.31z 版本范围、数据更新与重复查询

- [版本计算](Vnpm/Api/ArbReportRange.lean)与 [CLI](Vnpm/Audit/Advisory.lean)共同使用计算函数，跨进程仅发送可用版本和更新状态等下层信息。[9 条定理](Vnpm/Proofs/ApiArbReportRange.lean)覆盖上下文往返、成功和失败、版本记录与间接判断。
- [522 对、8 组拒绝](scripts/js/arb-report-range.cjs)覆盖新增、移除、缓存复用、重复计算和失败后的字段。另测组装 390 对、CLI 缓存 8 组精确比较、24 步交叉读取与 74 组含交错分类的用例。TAP 通过 47 个上游文件、153 个补充文件及 4 个树消费复测文件。见[差异记录](docs/UPSTREAM.md)。

### P11.12d.9d.31aa 报告缓存与 CLI 交叉读取

- [缓存入口](Vnpm/Runtime/ApiReportCache.lean)共用 CLI 的内容存储和索引更新。按 UTF-16 记录文本长度，按原 UTF-8 字节保存数据。[8 条定理](Vnpm/Proofs/ApiArbReportCache.lean)覆盖目录、键、记录、无效请求拒绝及读写互斥。
- [48 对、12 组拒绝](scripts/js/arb-report-cache.cjs)覆盖双向读取、中文、表情符号、覆盖与重写。复测解包、单节点安装及 CLI 缓存，原始时间与索引的核对见[上游地图](docs/UPSTREAM.md)。TAP 通过 47 个上游文件、154 个补充文件及 4 个树消费复测文件。

### P11.12d.9d.31ab 计算请求合并及缓存更新

- [计算器](workspaces/arb-report-calculator.cjs)按名称与来源合并计算，分别复用包数据和磁盘读取。先按顺序启动两次读取，均返回后才载入，状态改变时写回。[9 条定理](Vnpm/Proofs/ApiArbReportCalculator.lean)核对步骤、顺序、次数及计时标签。
- [524 对、7 组拒绝](scripts/js/arb-report-calculator.cjs)核对并发、重复读取、错误身份、元数据缺失及写入失败，另复测版本范围、磁盘缓存、依赖图、版本选择与请求。见[缓存差异记录](docs/UPSTREAM.md)。TAP 通过 47 个上游文件、155 个补充文件及 4 个树消费复测文件。

### P11.12d.9d.31ac 公开报告入口与预载包数据

- [公开入口](workspaces/arborist/lib/audit-report.js)连接清单、请求、版本计算和图组装。包数据与打包共用 Lean 请求计划，命中内存数据时保留原来与磁盘读取的先后次序。[单测](Tests/Api.lean)核对两处计划的完整结果与无效来源。
- [320 对](scripts/js/arb-report-load.cjs)核对公开入口、二次计算、原对象关联、缓存和日志。复测请求 576 对、计算器 524 对和打包元数据 347 对直接比较等。TAP 通过 48 个上游文件、156 个补充文件及 4 个树消费复测文件。独立核对 mock-registry 构造器导入和快照，见[上游地图](docs/UPSTREAM.md)。

### P11.12d.9d.31ad 公开安装入口与落盘结果

- [公开 reify](workspaces/arborist/lib/arborist/reify.js)把私有状态传给已有的安装步骤，快速报告复用公开装载入口。实际文件操作限于受控的临时项目，测试全部离线且忽略脚本。
- [72 对](scripts/js/arb-reify-public.cjs)覆盖旧包清理、工作区、链接、开发依赖、无效清单、预览及全局冲突。复测调用顺序 288 对、安装步骤 520 对、构造器 4,370 对与报告装载 320 对。TAP 通过 48 个上游文件、157 个补充文件及 4 个树消费复测文件。特殊文件保留情形见[记录](docs/UPSTREAM.md)。

### P11.12d.9d.31ae 只读的锁文件字符串与上游类入口

- [lockfileString](workspaces/arborist/lib/arborist/index.js)按原选项构建或复用理想树，再调用已验证的格式化路径。[240 对](scripts/js/arb-lock-string.cjs)核对三版锁文件、制表符及换行、工作区、无效清单、树复用和原始文件完全不变。另测序列化异常和参数对象身份。
- 复测格式化 1,340 对、理想树入口 288 对和公开安装 72 对。TAP 通过 49 个上游文件、158 个补充文件及 4 个树消费复测文件。单独读取上游 test/arborist/index.js 的进程覆盖数据，确认命中候选序列化语句恰好 4 次。

### P11.12d.9d.31af 显式清理、工作区过滤与命令链接

- [prune](workspaces/arborist/lib/arborist/index.js)复用已验证的理想树标志与安装入口。显式调用不受自动清理开关影响，按工作区设置限定作用范围。[55 对](scripts/js/arb-prune.cjs)核对过滤前后文件树、已删除的命令链接、保留的 .bin 及依赖图。
- 同步文件系统任务顺序的 55 对连续通过五轮。另复测安装 72 对、理想树标志 812 对和锁文件字符串 240 对。TAP 通过 50 个上游文件、159 个补充文件及 4 个树消费复测文件，包含原 test/arborist/pruner.js 的 7 个子测试及快照。见[并发与运行环境记录](docs/UPSTREAM.md)。

### P11.12d.9d.31ag 重复包名与去重入口

- [公开去重](workspaces/arborist/lib/arborist/index.js)优先装载虚拟树，异步失败时读取实际树，保持索引键的原值与次序。[13 条定理](Vnpm/Proofs/ApiArbDedupe.lean)证明 [CLI 计数表](Vnpm/Install/Command.lean)与树中出现次数一致、只选重复名、先后次序和公开掩码与 CLI 一致。
- [1,024 对、12 组拒绝](scripts/js/arb-dedupe.cjs)核对属性读取、回退与失败顺序、对象身份、更新范围和原选项不变。复测清理 55 对、公开安装 72 对、CLI 安装预览 253 组。TAP 通过 51 个上游文件、160 个补充文件及 4 个树消费复测文件，含原 test/arborist/deduper.js 两种来源及快照。

### P11.12d.9d.31ah 显式报告、工作区范围与可选安装

- [入口计划](Vnpm/Api/ArbAudit.lean)与 CLI 共用全局错误。禁用锁时先读取实际树再构建理想树。工作区包含、排除顺序保留，安装启动后先结束计时再等待安装。[12 条定理](Vnpm/Proofs/ApiArbAudit.lean)核对实际计划、有效范围与 CLI 匹配、固定布尔开关和错误。
- [1,408 对、12 组拒绝](scripts/js/arb-audit.cjs)核对两种来源、异常、回调顺序、安装任务与对象身份。复测报告装载 320 对、安装 72 对、独立 CLI 608 组和 57、20 组补充检查。TAP 通过 52 个上游文件、161 个补充文件和 4 个树消费复测文件，含原 test/arborist/audit.js 的 8 个子测试与快照。

### P11.12d.9d.31ai 两种扩展的上游安装测试

- [原测试转接](scripts/api_arb_tap.py)增加 packageExtensions 与 npm 扩展安装的 31 个子测试。原断言包括四种安装策略、依赖边、覆盖、重装、工作区以及锁文件恢复。单独核对构造器、模块身份和调用次数，见[记录](docs/UPSTREAM.md)。
- TAP 通过 54 个上游文件、161 个补充文件和 4 个树消费复测文件。独立统计候选适配器 211 个文件、19,912 个覆盖计数点。

### P11.12d.9d.31aj 项目根与缓存共用及补丁原测

- [共享目录验证](Vnpm/Api/ArbReifyExtract.lean)仅允许项目内合法包目录，核对三棵实际缓存子树。[5 条定理](Vnpm/Proofs/ApiArbReifyProject.lean)覆盖路径一致性、两向隔离与拒绝。原分离根的条件和测试不变。
- [解包对照](scripts/js/arb-reify-extract.cjs)增至 132 对、26 组拒绝、2 组保留差异。复测补丁 224 对、单节点安装 768 对和公开安装 72 对。TAP 通过 56 个上游文件、161 个补充文件和 4 个树消费复测文件。含补丁 16 个、目录 2 个原始子测试，见[原失败与导入记录](docs/UPSTREAM.md)。

### P11.12d.9d.31ak linked 安装后清理与项目外本地包

- [清理计划](Vnpm/Api/ArbReifySweep.lean)区分项目内目录和外部 file: 目标。保留链接，外部包不参与项目清理。[5 条定理](Vnpm/Proofs/ApiArbSweepOwner.lean)给出忽略、选中、拒绝的充要条件以及获选目录的末级和分量约束。
- [原版对照](scripts/js/arb-sweep-owner.cjs)新增根与工作区 48 对、外部目录保护 9 组。原始 isolated-mode.js 全部 59 个子测试通过，核对 88 次构树。累计 57 个上游文件、161 个补充文件及 4 个树消费复测文件，见[复测记录](docs/UPSTREAM.md)。

### P11.12d.9d.31al 构树期间复用异步 Lean 通道

- [按次建立会话](workspaces/arb-ideal-session.cjs)仅在第一次异步查询时打开，完成或异常后等待关闭。并行或嵌套构树分别持有各自的通道。构树完成后的回调走独立查询。生命周期和异步上下文隔离属于 Node 主机边界。
- [树与缓存对照](scripts/js/arb-ideal-session.cjs)新增 28 对、5 组保护，复测公开构树 288 对与 6 组拒绝。libnpmexec 27 个 TAP 文件和 Arborist 原有 57 个上游文件、162 个补充文件与 4 个树消费复测文件通过。见[通信测试与计时记录](docs/UPSTREAM.md)。

### P11.12d.9d.31am 缺版本元数据与理想树原测

- [缺版本判断](Vnpm/Api/ArbIdealMissing.lean)让树解析在预取后记住只有包名的失败记录，避免重复请求。普通下载、版本明确、名称冲突及要求核验的元数据仍走原检查。[8 条定理](Vnpm/Proofs/ApiArbIdealMissing.lean)覆盖判断、字段、请求失败、候选分支和 CLI 错误。
- [清单对照](scripts/js/arb-ideal-missing.cjs)新增 48 对和 6 组错误。累计 TAP 通过 58 个上游文件、162 个补充文件及 4 个树消费复测文件。原始构树 142 项和隔离安装 59 项逐行核对嵌套计划与断言，见[记录](docs/UPSTREAM.md)。

### P11.12d.9d.31an 严格安装中的链接检查与重建原测

- [链接槽检查](workspaces/arb-reify-link.cjs)通过已检查父目录的文件描述符调用异步 lstat。只有 ENOENT 按空槽处理。[独立用例](scripts/js/tap-arb-reify-link.cjs)检查失败时的原异常身份、逻辑路径、文件内容和三份回滚记录。
- [上游回调对照](scripts/js/arb-tap-mocks.cjs)检查全部 63 次注入及实际调用。累计 TAP 通过 59 个上游文件、162 个补充文件及 4 个树消费复测文件，含原版 rebuild 的 66 项及 656 行嵌套结果。另复测链接、单节点、稀疏目录、重建入口与公开安装共 1,960 对，见[记录](docs/UPSTREAM.md)。

### P11.12d.9d.31ao 稀疏目录的并发创建与部分失败

- [目录创建决策](Vnpm/Api/ArbReifyPath.lean)区分首次成功、后续分量成功、并发冲突和其他异常。仅在确认 EEXIST 对应目录后继续，首次成功立即登记清理范围。新增 [5 条定理](Vnpm/Proofs/ApiArbReifyPath.lean)覆盖归属、重查条件与错误路径。目录类型和文件描述符有效性仍依赖主机。
- 新增 16 路并发、目录与文件替换、错误身份和部分回滚用例。复测移动、稀疏目录、链接、恢复、解包、安装入口和公开安装共 2,055 对、81 组拒绝及 3 组保留差异。

### P11.12d.9d.31ap 全局安装的首个包目录与嵌套依赖

- [全局安装计划](Vnpm/Api/ArbReifyGlobal.lean)验证顶层包名和范围，从库目录逐层创建。接受的路径保持本地稀疏目录规则。[6 条定理](Vnpm/Proofs/ApiArbReifyGlobal.lean)覆盖返回分量、顶层包、范围和错误。
- [20 对、17 组拒绝](scripts/js/arb-reify-global.cjs)使用临时前缀和本地归档，覆盖普通与作用域名、内置依赖、禁止命令链接、预览、linked 选项及命令冲突。另复测稀疏目录 256 对、命令检查 2,432 对及公开安装 72 对。时钟与日志处理见[记录](docs/UPSTREAM.md)。

### P11.12d.9d.31aq 全局命令与手册页的移除和恢复

- [文件范围](Vnpm/Api/ArbGlobalBin.lean)只接受前缀目录中合法的命令名与手册分区。每次操作检查当前链接指向已登记包内的有效分量。文件名和临时名成对登记，清理只解除单个链接。[7 条定理](Vnpm/Proofs/ApiArbGlobalBin.lean)给出目录布局、目标归属、路径分量与错误性质。
- [24 对、24 组拒绝](scripts/js/arb-global-bin.cjs)覆盖移除、升级、改名和失败恢复。复测全局安装 20 对、可选失败 2,608 对、临时移动 384 对、稀疏目录 256 对、清理 136 对、路径 219 对、安装步骤 520 对及公开安装 72 对。主机边界见[记录](docs/UPSTREAM.md)。

### P11.12d.9d.31ar 依赖树读取中的 Git 定位符

- [依赖清单](Vnpm/Api/ArbIdealLocator.lean)在创建节点前识别可重复解析的 SSH 地址。[7 条定理](Vnpm/Proofs/ApiArbIdealLocator.lean)覆盖来源、身份和版本一致、验证路径及禁用 Git 时的拒绝。
- [64 对、15 组拒绝](scripts/js/arb-ideal-locator.cjs)含普通和作用域包、直接和间接依赖、范围与精确版本、可选边及错误清单。共享打包代码另测 libnpmpack 的 12 个原文件。复测与待修的异常文本见[记录](docs/UPSTREAM.md)。

### P11.12d.9d.31as 无效归档文本的建树与安装

- [清单分支](Vnpm/Api/ArbIdealDamaged.lean)区分无法解析的文本和缺少的地址。构建依赖树时保留原字段，下载目标为空，安装时沿用损坏节点的移除流程。[9 条定理](Vnpm/Proofs/ApiArbIdealDamaged.lean)覆盖上下文无关性、解析结果、归档拒绝、验证及身份约束。
- [72 对、21 组拒绝](scripts/js/arb-ideal-damaged.cjs)对照实际树、锁、文件、日志和缓存次数。含数字文本的边界及单文件运行情况见[记录](docs/UPSTREAM.md)。

### P11.12d.9d.31at 安装原测与归档委托

- [适配测试](scripts/api_arb_tap.py)已对 vnpm 运行 Arborist 全部 60 个原测试文件、163 个补充文件和 4 个树消费复测文件。独立计数覆盖 216 个 JS 文件。逐行核对 `reify.js` 的 1,504 行计划和断言，含原有的文件系统条件跳过。
- [调用记录](scripts/js/arb-tap-mocks.cjs)验证 14 次模拟、45 次解包和 17 次实际委托，检查并发目录创建和注入错误。复现和边界见[上游地图](docs/UPSTREAM.md)。仍需核对可见原型和工作区导出的声明类型。

### P11.12d.9e 工作区入口、继承和方法形态

- [Arborist](workspaces/arborist/lib/arborist/index.js) 将理想树状态、请求副本、建树和裁剪放回对应继承层，恢复安装层构造次序与异步方法签名。同步核对 Node、Link、配置类的公开成员声明顺序。增加 13 对[构造与继承测试](scripts/js/arb-constructor.cjs)，含替换父层方法、异常接收者及拒绝时机。
- 在原有 260 项清单之上，[工作区复核](scripts/check_workspace_api.py)分别加载两套入口，对照 12 包的 462 项属性描述，验证 12 组反例。范围与证据索引见[工作区清单](docs/WORKSPACES.md)。复测 101 个上游文件、240 个补充文件和 4 个树消费复测，统计方法和已知差异见[上游地图](docs/UPSTREAM.md)。
- P11.12d 的核对范围为这版工作区公开入口及记录在案的调用、流、状态与错误分支。未证明任意 JS 程序下的等价性。库适配器依赖 Node 与开发构建，尚未独立分发。P11 的平台、发布包和整体验收仍开放。

### P11.12d.9e.1 安装归档的调用会话

- [安装入口](workspaces/arborist/lib/arborist/reify.js)为一次 reify 延迟建立单独的 Lean 请求通道，建树、解包字节与同步图决策的生命周期保持独立。无归档决策时不创建额外进程。
- [调用复核](scripts/js/arb-reify-session.cjs)覆盖 16 对逐条对照、4 对并发日志和 8 组同时安装、拒绝、关闭与迟到回调。用 8 个归档时，安装期间 16 次元数据决策从 16 个单次进程降到 1 个进程。复跑全部 Arborist 适配原测和补充文件，测量范围见[上游地图](docs/UPSTREAM.md)。

### P11.13a Windows 安装布局下的 Bash 路径转换

- [npm](bin/npm) 和 [npx](bin/npx) 在默认 MSYS 下由 shell 自动转换路径。仅 Cygwin 或设置了任一转换控制变量时，才显式转换脚本所在目录。WSL 选择同目录 node.exe 时转换完整脚本路径。转换失败不启动子进程。
- [启动器复核](scripts/check_launchers.py)用 Linux Bash 比较 128 对 MSYS/Cygwin 情形，另查 16 组 WSL 分派与 32 组源码链接。复测原有 271 项 CLI 与模块场景、48 项前缀选择及错误和信号处理。模拟范围和原生平台缺口见[上游地图](docs/UPSTREAM.md)。

### P11.13b 两种全局布局与不可执行文件

- [启动选择](Vnpm/CLI/Launcher.lean)按配置搜索顺序检查直接目录与 lib 目录。只有通用启动器一致、本次命令入口完备且原生文件有执行权限时才选用。npx 另查自己的脚本。候选均不合格时回到自带程序。
- [9 条定理](Vnpm/Proofs/Launcher.lean)覆盖命令选择、候选资格、来源、优先级、次选和项目配置限制。[Lean 测试](Tests/Launcher.lean)枚举 16 组文件观察值、7 种命令拼写和不同顺序。[198 组实际路径和启动](scripts/check_launchers.py)含独立的直接目录与 lib 目录、配置环境变量与用户配置。
- 文件检查与权限的信任条件见[原生接口](docs/NATIVE.md)，验证范围见[证明索引](docs/PROOFS.md)与[上游地图](docs/UPSTREAM.md)。

### P11.13c 启动器调度与分发包复测

- [JS 调度测试](scripts/js/launcher-platform.cjs)直接加载发行脚本，在 Linux 和 Windows 两套模拟接口检查 184 项平台选择、异常、参数、进程和信号行为。另有 18 对真实 Linux 同步回退比较。
- [分发回归](scripts/check_release.py)在全局、项目和迁移后的目录额外校验前缀与两个入口的完整路径、版本、npx 调用和打包后的脚本。两次独立归档逐字节一致，6 对安装操作与 204 次启动器核对通过。构建平台与摘要见[上游地图](docs/UPSTREAM.md)。

### P11.13d.1 大项目的离线基线与依赖合并

- 固定原版、开发入口和安装私有包各执行全套冒烟。三次均有 6 个文件通过，large-install.js 在本地镜像缺数据，保留失败。单列[离线规模对照](scripts/benchmark.py)，将 ci 扩到 1,306 个不同的本地归档。逐个检查目标文件和完整快照，不能替代原冒烟。
- [依赖收集](Vnpm/Graph/Dependency.lean)先记录同名首个工作区，反向保留最后一条有效声明。[等价证明](Vnpm/Proofs/Dependency.lean)覆盖任意列表。另有 37,449 组[可执行枚举](Tests/Graph.lean)，覆盖大小写、顺序、六种类型和原始字段。
- 同规模无锁 install 在 40 秒内仍未结束。继续检查队列排序、路径处理及边的重新绑定。

### P11.13d.2 安装优先级与排序

- [节点排序](Vnpm/Resolver/Requirements.lean)对当前树的每个待排节点计算一次物理深度与路径排序键。[依赖队列](Vnpm/Resolver/Ideal.lean)和 [bin 归属](Vnpm/Install/BinLinks.lean)共用实现。换树后重新计算。
- [队列测试](Tests/Ideal.lean)检查同键稳定性、大小写、不同深度、已访问与已移除项。[链接测试](Tests/BinLinks.lean)检查同一目标竞争。1,084 组离线理想树差分与 1,306 包 ci 通过，等量无锁安装仍超时。

### P11.13d.3 图索引的路径计算

- [目录索引](Vnpm/Graph/Tree.lean)记录项目根和节点路径对应的相对祖先目录。[候选组](Vnpm/Resolver/Candidate.lean)与[放置后重连](Vnpm/Resolver/Mutation.lean)传入上一轮缓存，重新检查每条路径的存在、链接、物理父目录和全局标记，重建时只保留本轮的非根目录键。
- [证明](Vnpm/Proofs/Tree.lean)对任意缓存与节点表给出相同的定位和声明结果，包括错误。[测试](Tests/Graph.lean)覆盖删父、链接替换、重定位、全局开关和错误清单。图及解析对照 11,243 组通过。1,306 包首次在原限时内完成无锁完整对照，继续检查余量。

### P11.13d.4 重连校验与无锁安装

- [验证记录](Vnpm/Graph/Validity.lean)携带完整声明、来源信息、候选信息和校验结果等式。[依赖图重连](Vnpm/Graph/Tree.lean)只把旧位置当作查找提示，有锁元数据的分支总是重算。每次都重新解析目的位置与本地 peer 关系。
- [定理](Vnpm/Proofs/Tree.lean)覆盖成功、错误、出边、反向表和锁数据。[回归测试](Tests/Graph.lean)包含变更目录、候选版本与链接、无效字符串和备用范围、清单重排、增加与删除节点。
- [默认差分](scripts/benchmark.py)加入无锁安装 1,306 个本地归档。保留 40 秒子进程上限、原有大图查询与五档 ci。三轮无锁对照均通过，离线替代样本和原冒烟分开记录。

### P11.13d.5 候选来源与组隔离

- [每次来源访问](Vnpm/Resolver/Ideal.lean)创建一个延迟求值的[初始候选组](Vnpm/Resolver/Peers.lean)。同一来源的普通声明从同一个只读起点独立展开，peer 保持已有组的语义。可复用候选与可选 peer 的捷径仍先于初始化错误。
- [等价证明](Vnpm/Proofs/Ideal.lean)逐条比较原流程。[候选测试](Tests/Ideal.lean)核对普通兄弟互不污染、两类 peer、失效启动输入、请求次数和顺序。

### P11.13d.6 候选树的共享内存

- [索引与重连](Vnpm/Graph/Tree.lean)先重新收集声明和计算边。整组声明相等时沿用列表，边的全部字段相等时沿用上轮记录。各版本仍然有独立的索引、反向表和状态。[测试](Tests/Graph.lean)逐字段变更，并对不同长度和次序的旧表复测。
- [证明](Vnpm/Proofs/Tree.lean)覆盖任意历史边和验证记录。单轮本地无锁安装的 vnpm 峰值从约 312 MiB 降至 89 MiB，完整输出和文件树一致。

### P11.13d.7 九轮本地安装测量

- [基准入口](scripts/benchmark.py)保留原有七个场景，增加有锁 ci 和无锁 install 各 1,306 个本地归档。九组各九轮，另七对预热全部完成。无锁 vnpm 中位数约 12.17 秒、峰值 RSS 中位数 94.13 MiB。[数据与口径](docs/PERFORMANCE.md)列出两端测量和适用边界。
- 仍保留真实 large-install.js 离线缺失、两端请求数量差异和原生平台复核目标。

### P2.1 JavaScript 数字选项与精确文件数字

- [数值解析](Vnpm/Config/Numeric.lean)把符号、整数有效位和指数分开，过长指数仍逐位校验。[纯整数转换](Vnpm/Data/Binary64.lean)处理 53 位二进制有效数字、中点取偶、次正规数、进位溢出、舍入区间内的最短十进制表示。保留 JSON、锁文件的精确 Decimal 和编辑原文字段。JavaScript 配置输出中正负零均显示为 0。
- [26 条定理](Vnpm/Proofs/Binary64.lean)验证邻近整数、二进制指数范围、进位、十进制精度选择和区间边界。范围见[证明说明](docs/PROOFS.md)。[Lean 回归](Tests/Validation.lean)含 1,024 个整数二次幂、次正规中点、语法错误和锁文件精度。
- [配置探针](scripts/check_options.py)增加 2,662 条输入，对新旧全部配置增加原始 JSON 文本比较。另有 [252 个 CLI 对照](scripts/check_config.py)，核对命令行、文件、环境、插值和写入。

### P2.2 before 的旧式日期

- [日期入口](Vnpm/Config/Before.lean)优先保留 ISO 与数字语法。带 T 的数字日期须满足 ISO 字段宽度。旧式输入用[分词与时钟](Vnpm/Config/LegacyDate.lean)读取英文月份、星期前缀、嵌套注释、AM/PM、时区名称和偏移量。时区修正后检查毫秒上限，越界诊断保留原始拼写。CLI 选项和独立 Arborist 共用解析，注册表元数据保持原来的 ISO 语法。
- [14 条定理](Vnpm/Proofs/LegacyDate.lean)与[Lean 回归](Tests/Validation.lean)覆盖日期推断、过午夜、时间偏移、解析优先级和失败。六种时区设置各有 307 个显式和 2,410 个生成输入，另有 [384 个 CLI 读取](scripts/check_config.py)、1,458 个新增写入和 [486 个新增独立 Arborist 选项](scripts/check_arborist.py)。未穷尽 V8 的宽松分词、历史时区或全部扩展年。

### P2.3 配置选项的 URL 规范化

- nopt 的五类 URL 键在 [checkedUrl?](Vnpm/Config/Url.lean) 使用[选项语法](Vnpm/Config/UrlOption.lean)及[主机与端口](Vnpm/Config/UrlHost.lean)。处理路径段、百分号、UTF-8、协议默认端口、IPv4、IPv6、文件盘符、查询和片段。其余调用原 url? 的模块保留原有解析策略。
- [域名转换](Vnpm/Data/Idna.lean)使用[字符表](Vnpm/Data/IdnaData.lean)和 [Punycode](Vnpm/Data/Punycode.lean)。表按固定 Node 的 Unicode 17.0、Ada 4.0.0 生成，[生成检查](scripts/check_url_data.py)遍历码位。运行路径只在 Lean 处理字符串。国际化标签的组合和检查针对当前基线，尚未证明完整 URL 规范或各平台版本等价。
- [36 条定理](docs/PROOFS.md)及[单测](Tests/ConfigRead.lean)覆盖取值界限、压缩顺序、表查找、编码段往返和配置入口。[10,106 组选项](scripts/check_url_options.py)和 [720 组命令](scripts/check_config.py)纳入默认差分。

### P2.4a 共享 npmrc 解析器

- [INI](Vnpm/Config/Ini.lean) 保留顶层键的首次位置、重复数组和未插值的嵌套对象。单引号去除后尝试解析 JSON，双引号保留给 JSON 解析，非引号文本按转义规则处理行内注释。配置数字单独转换，不更改锁文件的十进制精度。
- [读取](Vnpm/Config/Input.lean)和编辑共享一份解析逻辑。保存先写本层标量与数组，再按顺序写有内容的分节，避免将子键提升到根层。[14 条定理](Vnpm/Proofs/Ini.lean)和[单测](Tests/Config.lean)涵盖数组、重复赋值及字段保留。
- [默认差分](scripts/check_ini.py)对比 1,988 份文档的有序 JSON 和完整保存内容。另有数组下标分节、分节在配置命令中的取值与报错待完成。

### P2.4b 数组下标和分节

- [数组更新](Vnpm/Config/IniArray.lean) 以路径和区间区分显式 null 和未赋值的空位。JSON 中两者均为 null，INI 保存空位写作 undefined。数组支持按下标更新、截断、延长及在子节中写入对象。[分节处理](Vnpm/Config/Ini.lean)区分转义别名和点路径的先后顺序。
- vnpm 每份文件允许下标和长度操作累计额外补 100,000 个空位。超过此值会在[加载](Vnpm/Runtime/Config.lean)时返回错误，不执行后续写入。这是本实现的资源限制。显式列出的元素不计入该额度。
- [12 条定理](Vnpm/Proofs/IniArray.lean)与[测试](scripts/check_ini.py)覆盖元素读回、保留其余位置、空位和额度。默认对照现有 6,998 份文档和 9 个错误命令，另有 12 项仅 vnpm 的拒绝测试。

### P2.4c 配置文件的结构化值

- [脚本策略](Vnpm/Lifecycle/Policy.lean)按来源读取单个或数组字符串，保留同一数组内的顺序。全量回归发现项目配置 `allow-scripts=p` 在重建时丢失，现已修复，含新增 68 组的 476 组重建 CLI 通过。核查 5 条定理。
- [类型](Vnpm/Config/Schema.lean)保留数组、分节、JSON 对象及键顺序。[读取](Vnpm/Config/Input.lean)区分列表字符串与数组元素，按展开后的键覆盖原位置。配置查询保留数组，普通命令检查每个元素再重组。对象不能转换为文本时整次读取失败。
- [写入](Vnpm/Commands/Config.lean)在副本上逐项处理，保留报错前的诊断，持久化仍使用未插值的原始文档。[环境导出](Vnpm/Config/Export.lean)排除对象并递归处理数组。[18 条定理](Vnpm/Proofs/IniLayer.lean)覆盖结构、转换、诊断追溯和编辑副本。
- [新增命令差分](scripts/check_ini.py)包含 668 组，另有 [176 组环境检查](scripts/check_env.py)。早期 198 组的 85 处差异全部修复。尚需处理 undefined、特殊属性、复杂校验报错组合和平台差异。

### P2.5a 作用域的写回来源

- [scope](Vnpm/Config/Defaults.lean) 在环境导出后归一化优先级最高的值。用户、项目或全局文件仅在被选为来源且需要补 @ 时产生待保存字段。编辑、修复及其他已有保存入口共享 Layer.document。原始文本仍用于核对磁盘是否在读取后发生过变化。
- [11 条定理](Vnpm/Proofs/ConfigScope.lean)覆盖幂等、优先级、其他来源、原始快照和待写值。[432 组命令](scripts/check_ini.py)对照插值、布尔、数组与对象、已带前缀、三层文件、CLI 和环境覆盖。

### P2.5b 写入目标与 undefined

- [配置编辑](Vnpm/Config/Edit.lean)按来源及键的赋值顺序合并 global 和 location。只有 user、project、global 可以取得写入目标。其他值按 [命令](Vnpm/Commands/Config.lean) 的校验顺序报告失败，不回落到用户文件。
- [配置值](Vnpm/Config/Schema.lean)保留显式 undefined 和列表中的位置。读取、JSON 省略、数组 null、环境输出和诊断分别处理。[14 条定理](Vnpm/Proofs/ConfigLocation.lean)覆盖来源选择、无效目标分派、数组位置和下层值遮蔽，其中 slot_json 位于 [IniLayer](Vnpm/Proofs/IniLayer.lean)。
- [默认差分](scripts/check_ini.py)新增 393 组位置及 320 组 undefined。实际核对 6,361 组配置命令，含这 713 组。更复杂的逐项告警、路径及平台行为继续跟踪。

### P2.6a 默认前缀和 DESTDIR

- [默认差分](scripts/differential.py)使用相同临时安装根比较完整配置中的绝对路径，并单独复跑开发版原有的 67 组前缀命令。
- [默认前缀](Vnpm/Config/Input.lean)和[配置库](Vnpm/Api/ConfigLoad.lean)共享来源选择。非空 PREFIX 优先。未显式指定时，win32 参数取 node 可执行文件所在目录，其他平台取上一级并考虑 DESTDIR。选中的文本再按配置路径展开。[相对暂存路径](Vnpm/Config/Paths.lean)保留多余的上级目录分量，能从工作目录继续解析。
- [14 条定理](Vnpm/Proofs/ConfigPrefix.lean)及 [3,696 组数据](scripts/check_env.py)、[307 组命令](scripts/check_cli.py)通过。最初 160 组新增命令里有 147 处差异。另 80 组经过真实临时目录和派生的全局配置文件，验证各层覆盖。这里的 win32 是 Linux 主机上的 Config.platform 输入。

### P2.6b 盘符、共享目录与模块布局

- [WinPath](Vnpm/Config/WinPath.lean)按从右到左的参数顺序解析盘符、每盘当前目录、共享目录和设备路径。项目发现、读取配置和 [root](Vnpm/Config/Paths.lean) 使用宿主路径。Windows 全局目录直接取前缀下的 node_modules。现有 POSIX 路径和 Windows 路径共用分量规约。
- [12 条定理](Vnpm/Proofs/WinPath.lean)及 [10,401 组路径和 4,725 组字段](scripts/check_config_windows.py)通过。以 Linux Node 的 path.win32 为参照。没有运行原生 Windows 进程、驱动器环境和文件系统，启动器及其他命令仍有平台限制。

### P2.6c 终端与环境默认值

- [配置层](Vnpm/Config/Layers.lean)保留 stdout 与 stderr 的独立终端状态。CLI、配置库及交互命令共用对应的终端与 CI 判断。编辑器和 shell 的定义在加载时解析变量，编辑模板保留原拼写。[终端输出](Vnpm/CLI/Progress.lean)先格式化外部文本，再插入编辑器返回后的刷新帧。
- [终端对照](scripts/check_config_terminals.py)覆盖 528 个命令、另有 180 组环境默认值对照。专项共 7,376 组配置与路径命令及 114 组执行终端测试通过。[15 条新增定理](Vnpm/Proofs/Progress.lean)覆盖进度开关、颜色、变换后状态、结果与重定向。长任务的周期刷新仍未复刻。

### P2.6d 本地命令颜色

- version、pkg、ls、explain、fund、diff、缓存信息及脚本环境按标准输出决定颜色，缓存和依赖树诊断等按标准错误决定。脚本环境中的 COLOR 覆盖继承值，命令解析和用户的 color 配置保持原样。
- [9 条定理](Vnpm/Proofs/CommandColors.lean)及 [712 组新增命令对照](scripts/check_config_terminals.py)通过。连同 528 组配置终端和 180 组环境默认值共 1,420 组。

### P2.6e 查询、安装预览及日志

- view、search、outdated、安装计划、doctor 等的标准输出与日志独立选色。日志标签和警告内的对象使用 stderr，嵌在文本中的 npm.chalk 样式沿用 stdout。变更仅涉及呈现。
- [新增对照](scripts/check_registry_colors.py)用本地元数据、虚拟项目和临时终端检查 260 组只读查询、176 组安装预览和本地命令。合并复测 1,856 组通过。[14 条定理](Vnpm/Proofs/RegistryColors.lean)检查输出、状态、错误和终端状态之间的关系。

### P2.6f 进度计时

- [进度状态](Vnpm/CLI/Spinner.lean)描述 200 毫秒启动、80/130 毫秒刷新、写入时清屏与重画、失去终端前台、恢复和关闭。已有的编辑器首帧改用相同转换。
- [18 条定理](Vnpm/Proofs/Spinner.lean)、[3,718 组受控时钟对照](scripts/check_spinner.py)及 1,420 组环境与终端回归通过。此项验证计时转换，实际周期调度单列复核。

### P2.6g 实际进度刷新

- [运行时](Vnpm/Runtime/Progress.lean)仅在配置与两个终端都允许时启动独立计时任务，串行化控制序列与实际写入。前台脚本、编辑器、init 和帮助查看器等交接终端。关停时等待刷新任务退出。每条诊断、JSON 与日志文件位置分别输出。
- [真实终端](scripts/check_progress.py)新增 28 组前台交接与 14 组延迟请求。合计 2,012 组命令、3,718 组计时序列通过。[5 条定理](Vnpm/Proofs/DisplayWrites.lean)验证分段写出不改动诊断、标准输出和状态。尚未逐一覆盖所有交互命令和异步消息的原始分段。

### P2.6h 查看器和前台命令

- [手册查看](Vnpm/Runtime/Docs.lean)、包地址和资助页面共用[退出结果](Vnpm/Runtime/OpenUrl.lean)。保留退出码、失败命令、数字颜色、JSON 和查看器不可用时的地址输出。只有实际启动查看器时才交接终端。
- [141 项终端和 6 项参数组合](scripts/check_viewer_terminals.py)连续 4 轮通过。另跑 20 项手册、121 项资金信息、1,371 项包地址、54 项 Git 地址和 16 项独立检查。[7 条定理](Vnpm/Proofs/Viewer.lean)覆盖退出结果与浏览器参数消费。

### P2.7a 依赖类型转换

CLI 和 JS API 共用依赖条件表。区分文件里的布尔标量、空值和单元素数组，按求值顺序报告首次转换、追加、构造集合和过滤失败。964 组独立对照通过。这里仍需补齐继承数组的原地追加与多层 NODE_ENV。

### P2.7b 跨来源的依赖配置

保留父层接收的原始追加顺序，在当前层写入独立去重数组。子进程沿用任一已完成层设置的生产环境，导出配置仍用展平前的副本。新增 1,704 组多层差分，合计 2,668 组通过。

### P5 复杂的 Git 引用

本地来源和镜像使用同一份 Git 引用表。按列举顺序登记 pull 请求的短名、完整引用和附注标签所指提交。在存在同名分支和标签时，版本选择跟随最后登记的名字。768 组引用表和 768 组版本目录与上游一致。98 组 CLI 完全一致，另 10 组确认上游返回的版本来自其他提交，vnpm 继续使用固定对象。

### P5 Git 的换行属性

读取固定提交上的属性，隔离源工作树、索引和本地覆盖。Lean 按字节执行换行转换并在分配前核对容量。932 个字节样本和 60 组端到端用例通过。仍需处理 ident、编码和其他检出细节。

### P5 Git ident

按文件原始对象 ID 展开 Git ident 标记，再处理换行。执行时区分流式和缓冲读取，保留不完整、跨行和外部格式的标记。4,650 组 Git 字节对照、20 组 CLI 通过。

### P5 Git 属性字面值

修正 `ident=set`、`text=unset` 等字面值与裸属性、负属性混淆的问题。只查询固定提交中与目标有关的规则，保留包内原始字节。52 组打包和安装差分通过。

### P5 Git Unicode 工作树编码

按 ident、换行、工作树编码的顺序转换，覆盖 UTF-16 与 UTF-32 大小端、标记、空文件和非法输入。新增 5,474 例字节和 14 组端到端验证。原生顺序以小端 Linux 为准，其他字符集和平台仍需逐项核实。

### P5 Git 单字节与 UCS 编码

支持三种单字节编码和 UCS‑2、UCS‑4 的 31 个名称。新增 4,398 组字节验证。14 组打包与安装按每组 367 个文件复查，包括保留的未识别名称和纯 UTF‑8 对照。

### P5 / P9 文件范围

目录、Git 的包文件选择与 diff 文件过滤共用受限的花括号解析。初查 48 组 Git 用例的 27 处差异中，与范围有关的 6 处已消除。保持其余样本，分别复查组合模式、相对路径及 Unicode 排序。

### P5 / P9 包内相对路径

处理 files 中的点段、回退、目录限定和末尾递归通配符。160 组目录和 45 组 Git 命令通过。最初的 48 组复查余下 15 组，涉及扩展通配符和 Unicode 顺序。

### P5 / P9 扩展通配符

实现路径段内的分组、重复和带后缀的否定。在原 48 组打包、安装、比较中，剩余 6 组差异仅涉及 Unicode 文件顺序。新增 267,190 次模式匹配、128 组目录和 51 组 Git 对照。

### P5 / P9 包内路径的英文排序

排序接口沿用已有的 [JSON 实现](Vnpm/Data/Json.lean)，严格校验整行和每个名次。修正运行库体积增加引起的打包目录超时，保留原测试及 180 秒上限。

最初的 48 组 Git 命令中发现 27 处差异，范围、相对路径、扩展通配符和多语言排序分步修正后 48 组均匹配。新增 10 批多语言文件名，总计核对 26 组目录和 78 组 Git CLI。清单和压缩包分别对照。

### P2.8a 工作区声明与虚拟树

- [路径匹配器](Vnpm/Config/WorkspacePattern.lean) 区分末尾斜线、连续双星、父段与显式隐藏名，复用字符类、UTF-16、花括号和扩展通配符。后续正向模式对相邻排除项的撤销和 [Arborist 接口](Vnpm/Api/ArbWorkspaceMap.lean) 共用函数。
- [虚拟树](Vnpm/Graph/Virtual.lean) 对未经磁盘规范化的键按声明分组，先以路径、再以名称建表，保留首次位置与最后一次赋值。根键、显式外部相对键均只参与字符串运算。磁盘目录扫描与命令行过滤器另行核对。
- 本批构建、单测、证明清单、34,164 次原始匹配、825 份虚拟映射、既有 108 个选择器与 51 个 CLI 对照通过。完整差分另按提交验证。

### P2.8b 工作区目录扫描

- [目录规则](Vnpm/Config/WorkspaceDisk.lean) 和 [扫描入口](Vnpm/Runtime/Workspaces.lean) 区分磁盘候选、包含隐藏名的排除规则、声明的前缀匹配。首个双星后用后缀动态规划，保留子目录和被后续声明选中的父目录之间的优先级，目录本身与末尾斜杠均参与排除。
- 540 组临时目录和 72 条进程对照一致，既有 51 条探测、108 个筛选结果与 P2.8a 两张矩阵复核通过。构建、单测与证明清单通过。目录扫描保持 512 层上限，不沿递归链接向下。非 ASCII 混合顺序的 14 份新探测中有 12 份顺序不同，列为下一步。

### P2.8c 工作区英文排序

- [工作区运行时](Vnpm/Runtime/Workspaces.lean) 对可打印 ASCII 使用 Lean 排序，其余路径复用 [ICU 名次接口](Vnpm/Runtime/PackageOrder.lean) 的工作区模式。使用现有 Node 搜索流程，子进程仅接收相对目录名并返回名次，按英文非数字顺序排序。禁止把打包清单的大写分组或数字比较带到此处。
- 修复最初 14 组混排中的 12 个顺序差异，扩至 18 组目录和 27 个 CLI 均一致。复查 540 组目录、825 份虚拟树、34,164 次段匹配、108 份选择结果、123 条 CLI 和共享打包接口的 471 份清单、26 份文件列表、78 条 Git 命令。构建、单测和证明检查通过。不同 ICU 版本及文件系统规范化仍待异机构建验证。

### P2.8d 显式选择

- [选择器](Vnpm/Config/WorkspaceSelection.lean) 保留包名和相对工作目录的精确路径，再匹配来自根相对路径和原参数的两份父目录模式。反斜线转分隔符只影响父目录模式，开头的 `./` 影响候选相对路径。复用已编译的匹配函数，保持过滤器的先后顺序。
- 初次 1,128 组中 98 组不同，现全部一致。另有 178 个进程对照含 28 个独立变更案例，重跑 P2.8a–c 的全部专项差分、构建、单测与公理检查通过。

### P2.8e 工作区错误

- [运行时错误](Vnpm/Runtime/WorkspaceError.lean) 分开处理清单缺失、目录、JSON 解析和无效内容。无效子项目会在输出前失败。显式工作区命令保留错误码，配置探测保留原始原因及 OS 退出状态。复用 [Normalize.requireContent](Vnpm/Package/Normalize.lean) 检查初始化与工作区的输入。
- 616 个诊断样例中的差异由 139 降至 35，剩余为包名类型和结果合并。已加入前 374 个声明、清单类型和目录场景，另复测 189 个初始化命令及五个 API 入口，均一致。构建、单测及证明检查通过。

### P2.8f 工作区键与结果显示

- [工作区键](Vnpm/Config/WorkspaceKey.lean) 先按类型和加载来源比较，只有显示时才转成文本。数字键和同样拼写的字符串可以同时存在，命令行的名称筛选只比较字符串。子包使用目录回退，根包允许缺名。[pkg 读取](Vnpm/Commands/Pkg.lean) 使用与脚本列表共用的浅层 JSON 合并，处理同名根、空标签、数组和索引键。
- 剩余 35 处异常输出差异均消除。复查 P2.8a–f，合计 37,971 次路径、映射和筛选比较及 1,376 次 CLI 对照。另跑 147 次 pkg get 和 101 次编辑，构建、单测与证明清单通过。图接口对外仍要求字符串名称，超出二进制浮点精度的数值名未穷尽。

### P2.8g 链接与工作区

- [链接状态](Vnpm/Config/WorkspaceWalk.lean) 保留双星是否在声明开头。开头双星不越过链接，后续双星在经过链接时被消耗，显式字面量或通配段可以继续。沿声明中的逻辑路径读取，仍忽略 node_modules 并保持 512 层上限。此前不进入目录链接的限制已按这套规则更新。
- 242 个临时目录模型中首轮有 104 处差异，现均一致。另有 95 个 CLI，含 38 个变更场景，重跑既有 558 个磁盘案例与 51 个工作区探测。构建、单测与 8 个证明通过。只在内部链接上做进程测试，未验证跨卷路径或目录并发替换。

### P11.13e 安装迁移与多包项目

- [连续工作区测试](scripts/check_release_projects.py) 在开发版及四个已移动的安装中各执行 13 组对照，包含选择失败、安装与 ci、列举和查询、定向修改、打包与 npx。检查六个链接、锁文件、具体修改对象和包内文件字节。保留原来的 6 组安装对照和 204 项启动器检查。
- Linux x64 两次打包一致，复测命令矩阵、工作区导出、17 个原生接口和 29 个生成文档 CLI。原版根 129 个测试文件和另外 15 个工作区共 104 个文件通过。三种冒烟模式仍各有 1 个文件失败，见[上游记录](docs/UPSTREAM.md)。缺少真实离线数据，其他平台仍待实测。

### P11.13f 本地嵌套依赖与缓存

- [解包请求](Vnpm/Runtime/Unpack.lean) 的 CLI 和直接 Arborist 入口都在第一份归档写入之前探测整批请求。冷缓存的重复归档各写一行，已命中项仍逐次按摘要验收。原先逐项探测会误读同批刚写入的内容，导致 52 个索引桶记录数偏少。
- [补充用例](scripts/check_nested_install.py) 使用上游大图的 1,306 个位置、1,178 份合成本地归档。十组有锁命令对照均一致，覆盖开发依赖、可选依赖、预置缓存和禁用 bin 链接。完整安装在 Linux x64 选中 1,264 个位置，普通冷缓存写入 1,264 行，预置共享内容后写入 1,084 行。构建、单测及六个新增定理检查通过。原始标签的离线错误提示差异单列跟进。

### P6 / P11.13g 依赖放置警告

- [放置器](Vnpm/Resolver/Place.lean) 在覆盖前捕获旧依赖的名称、版本和有效引用。保留项目根的无效请求、可选 peer、重复警告与顺序。[CLI](Vnpm/CLI/PeerReport.lean) 按原始深度和 UTF-16 长度显示摘要，求解成功、求解失败、ci 验证失败三条路径都能看到相应诊断。
- P11.13f 的本地归档配原标签，install 和 ci 缺少的九条警告现逐字节一致。共复查 114 组 CLI、439 条警告，另复测 2,019 组放置、1,084 棵目标树、262 组运行时求解。构建、单测与九个定理检查通过。导致安装终止的 ERESOLVE 详细错误和报告文件另行实现。

### P6 / P11.13h 安装冲突报告

- [候选组](Vnpm/Resolver/Peers.lean) 和 [放置器](Vnpm/Resolver/Place.lean) 分别保留导致失败的依赖来源。终端与 JSON 限制展开深度，文件按树中节点与入边数分配展开上限，保留全部可见来源，复用日志时间戳。写入失败时仍报告原依赖冲突，不在 JSON 中列出未能保存的报告。仅在已存在的真实目录独占新建文件。
- [专项对照](scripts/check_peer_errors.py) 的 73 组本地包、44 组本地模拟注册表调用检查退出码、原始输出、报告和项目副作用。复查此前 114 组警告、放置及求解对照与日志回归。七组调试日志有单列差异。构建、单测与证明清单通过，九个新增公开定理的公理检查通过。
