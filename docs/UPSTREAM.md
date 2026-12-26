# npm 源码与测试地图

本页的上游路径均以只读参考仓库 `~/projects/npm-src` 为根。基线为 `npm@12.2.3`，提交 `7acc37758c66bd6c7fb04d80e21b61c2e886a71a`（本次检出的 `latest`）。版本取自根 `package.json`。分支会移动，复现时按提交取文件。实测范围见下方基线记录。

## 仓库边界

根包提供 npm 和 npx。根 `package.json#workspaces` 展开后另有 16 个包，每个包有自己的 `package.json` 和测试入口。

| 位置 | 职责 | 先读的实现或测试 |
| --- | --- | --- |
| `bin/`、`index.js` | npm、npx 入口，shell、cmd、PowerShell 启动器，全局前缀选择 | `bin/npm-cli.js`、`bin/npx-cli.js`、`bin/npm-shim.js`、`test/bin/` |
| `lib/` | 进程、配置、分派、命令和输出 | `lib/cli/entry.js`、`lib/npm.js`、`lib/base-cmd.js`、`lib/commands/`、`lib/utils/` |
| `workspaces/config/` | `@npmcli/config`，选项定义、缩写、来源、路径发现及环境变量导出 | `lib/index.js`、`lib/definitions/`、`test/index.js`（相对该包，下同） |
| `workspaces/arborist/` | `@npmcli/arborist`，依赖图、锁文件、安装、审计，另有 arborist 诊断 CLI | `lib/arborist/index.js`、`lib/node.js`、`lib/edge.js`、`lib/link.js`、`bin/index.js` |
| `workspaces/libnpm*/` | 10 个库。执行用 `libnpmexec`，打包、发布和版本用 `libnpmpack`、`libnpmpublish`、`libnpmversion`，查询用 `libnpmsearch`、`libnpmdiff`、`libnpmfund`，权限和组织用 `libnpmaccess`、`libnpmorg`、`libnpmteam` | 各包的 `lib/` 与 `test/`，例如 `libnpmexec/test/with-lock.js` |
| `docs/` | 命令、配置、文件格式、帮助页生成 | 源文件在 `docs/lib/content/`，`docs/bin/build.js` 生成 `docs/content/`、`docs/output/` 和根 `man/` |
| `mock-globals/`、`mock-registry/`、`smoke-tests/` | 进程及全局变量替身、注册表模拟、跨进程验证 | 前两者看各包 `lib/index.js`，后者看 `test/fixtures/setup.js` |
| 根 `package-lock.json`、`node_modules/`、`DEPENDENCIES.{json,md}` | 依赖版本、随包分发的依赖及依赖图 | 根锁文件为 v3。Git 跟踪部分 `node_modules/`，本机还可能有未跟踪的开发依赖和指向原目录的绝对链接 |
| `scripts/`、`.github/workflows/` | 依赖准备、文档、检查、发布与平台矩阵 | `CONTRIBUTING.md`、`ci.yml` 和各 `ci-*.yml` |

需单独跟踪外部库提供的可观察行为。例如 `nopt` 和 `ini` 参与配置，`npm-package-arg`、`semver`、`npm-pick-manifest` 参与版本选择，`pacote`、`npm-registry-fetch`、`cacache`、`ssri` 和 `tar` 参与下载与解包，`@npmcli/run-script` 和 `bin-links` 参与执行与链接。不要仅按 `lib/commands/` 的文件个数估算工作量。

## 从 argv 到退出

1. `node .` 经 `index.js` 进入 `lib/cli.js`。直接 `require('npm')` 会抛错。安装后的 npm 从 `bin/npm-cli.js` 进入同一处。npx 先在 `bin/npx-cli.js` 插入 `exec`、转换部分选项并处理 `--`，真正的执行还会经过 `lib/commands/exec.js` 和 `libnpmexec`。
2. `lib/cli.js` 通过 `lib/cli/validate-engines.js` 加载 `lib/cli/entry.js`。后者创建 `ExitHandler` 和 `Npm`，调用 `npm.load()`。无命令时输出 usage 并设退出码 1。异常和正常结束都经过退出处理。
3. `lib/npm.js#load` 加载配置并保留命令原文。配置有效优先级从低到高为 `default < builtin < global < user < project < env < cli`。为定位配置文件，读取顺序则是默认、内置、CLI、环境、项目、用户、全局。还需处理限定来源的选项、隐式 workspace 和导出环境。单独的 `-v` / `--version` 在创建缓存、日志之前返回，`--versions` 则转入 `version` 命令。
4. `lib/utils/cmd-list.js#deref` 将 ASCII 大写字母转换为连字符加小写，依次试正式名、显式别名、所有拼写中的唯一前缀。缩写命中别名时继续取正式名。如 `installTe → install-test`、`install-cl → ci`。前缀唯一性按拼写计算。找不到命令时 `Npm.cmd` 抛出 `EUNKNOWNCOMMAND`。
5. `Npm.exec → execCommandClass` 处理递归子命令、usage、workspace、devEngines 和参数校验，再调用 `exec` 或 `execWorkspaces`。需同时兼容 `definitions` 和旧式参数处理。68 个顶层命令中，66 个直接对应 JS 文件，`stage/`、`trust/` 分别有 6、5 个注册子命令。另一些命令如 `patch` 在文件内部解析子命令。
6. `lib/utils/display.js`、`log-file.js`、`output-error.js`、`error-message.js` 和 `lib/cli/exit-handler.js` 决定输出、错误、日志和退出行为。保留 stdout、stderr、JSON、TTY、脱敏、信号和退出码的区别。

## 安装主线

在 `workspaces/arborist/lib/` 中，`arborist/load-actual.js` 读取磁盘，`arborist/load-virtual.js` 从锁文件恢复图，`arborist/build-ideal-tree.js` 计算目标图。目录父子关系、依赖边和符号链接各有语义，允许依赖环。以位置区分多个同名包。`can-place-dep.js`、`place-dep.js`、`override-set.js` 参与放置，`diff.js` 和 `arborist/reify.js` 负责计划与落盘，还要考虑 `isolated-reifier.js`、`rebuild.js`、`shrinkwrap.js` 及失败回滚。

| 入口 | 关键顺序和容易误判的行为 |
| --- | --- |
| `lib/commands/install.js` | 处理本地或全局目标、参数、脚本策略。无包参数的本地安装在允许根脚本时先跑 `preinstall`，再检查严格策略并 reify，最后跑余下生命周期和 `reify-finish`。有包参数时行为不同。 |
| `lib/commands/ci.js` | 拒绝全局模式和放松补丁校验的参数。使用独立 Arborist 实例加载 virtual 和 ideal，检查脚本策略、版本、补丁、packageExtensions 和扩展文件哈希。校验通过且非 dry-run 后才清理各项目的 `node_modules` 内容。设置 `save: false`、`ignoreExtension: true`，保留对扩展文件的哈希检查。 |
| `lib/utils/validate-lockfile.js` | 遍历 ideal inventory，在 virtual 中按位置查找并检查版本和补丁。不能把它直接建模成两个集合相等。扩展状态有额外检查。 |

## 上游测试入口

**以下命令均描述一次性隔离副本中的上游工作流。禁止在原仓库执行。** 使用符合根 `engines.node` 的 Node（`^22.22.2 || ^24.15.0 || >=26.0.0`）。在有独立 Git 元数据的临时克隆中准备依赖，隔离 HOME、全局 prefix、缓存、临时目录、配置和网络。不要共享可写目录或链接回原仓库。上游准备步骤 `node scripts/resetdeps.js` 会删除依赖目录、检出受跟踪依赖、重建 workspace 链接并安装和生成文件。仅导出归档无法直接运行这一 Git 工作流。

| 范围 | 在已准备好的副本根目录运行 | 说明 |
| --- | --- | --- |
| 根 CLI | `node . run test` | `test` 为 TAP，默认还跑 `posttest → lint`。根 TAP 的 `test-ignore` 排除所有 workspace。 |
| 单一文件定位 | `node . run test -- test/lib/npm.js` | 只用于定位。还有 `test/lib/cli/entry.js`、`test/lib/load-all-commands.js`、`test/lib/commands/ci.js`。 |
| 某一 workspace | `node . run test -w @npmcli/config`、`node . run test -w @npmcli/arborist` | 目标可换成 `libnpmexec` 等。按包读取 TAP 配置，Arborist 还有 `test/fixtures/cleanup.js`。 |
| 根和全部 workspace | `node . run test-all` | 实际展开为 `node . run test --workspaces --include-workspace-root --if-present`。另有 `node . run lint-all`。 |
| CI 拆分 | `node . test --ignore-scripts`、`npm test --ignore-scripts --workspace @npmcli/arborist` | 根和包分别运行测试，CI 另跑 lint 和 postlint。复现完整 CI 需保留这些任务，并记录 PATH 中的 npm 版本。 |
| 源码冒烟 | `node . run test -w smoke-tests` | `smoke-tests/test/fixtures/setup.js` 默认启动源码版 CLI，支持模拟注册表与代理。检查用例的外网需求。 |
| 发布包冒烟 | `./scripts/smoke-tests.sh` | 会改版本、打包并**全局安装 npm**。只在可丢弃的隔离系统中运行，连全局工具链也必须隔离。它与源码冒烟分开计数。 |
| 文档 | `node . run test -w docs`、`node . run build -w docs` | 文档测试与生成产物检查分开。 |

根 TAP 设置 `LC_ALL=sk`、600 秒超时，预载 `scripts/disable-agent-for-tests.js` 以支持 HTTP 拦截。参考 CI 覆盖 Linux、macOS、Windows 和多个 Node 版本，具体排除项见工作流。不要把本机一次运行外推到整个矩阵。

**盘点口径**。按该提交的 `git ls-tree -r --name-only` 统计，根 `test/` 下有 148 个文件，其中 `test/lib/commands/` 下有 77 个。根 `tap-snapshots/` 有 40 个文件。Arborist 的 `test/` 有 4,696 个文件，其中 4,636 个位于 `test/fixtures/`。这些数包含数据和辅助文件，不能当作断言数或覆盖率。

### 原版根 CLI 实测基线

在已有根与文档开发依赖的本机，可从 vnpm 执行 `python3 scripts/upstream.py test`。脚本检查复制后的链接、恢复固定提交并要求根 TAP 有完整的 129 个文件结果。开发依赖来自本地安装，未由 Git 对象锁定。执行 `python3 scripts/upstream.py docs` 可以单独验证文档构建，`stage-docs` 则将生成的 87 篇 Markdown、89 页 HTML 和 89 个手册页放在 vnpm 的 `.lake/build`。两项均不在上游目录执行。

在 Linux x86_64、Node 24.21.0、TAP 16.3.10 下，将已有的根与 docs 开发依赖复制到一次性目录，把绝对链接重定向至该副本并检查所有链接的目标，再以固定提交的 `git archive` 恢复受跟踪文件。使用独立 HOME、临时目录、prefix、缓存和配置，开启 npm 离线模式。在副本根运行了以下命令。

```sh
node . test --ignore-scripts -- --jobs=6
```

退出码为 0，TAP 顶层计划为 `1..129`，129 个测试文件均通过。上游按平台跳过 8 个子测试（7 项 Windows 启动器场景和 1 项环境变量大小写场景）。原版根 TAP 统计范围内的语句、分支、函数和行覆盖率均为 100%。此次没有运行 lint、16 个 workspace 独立套件或发布包冒烟。vnpm 的证据单列在 [ROADMAP](../ROADMAP.md)。

复现时需确认 Node 父进程能读取子进程 stdout。本次受限环境中抽跑 5 个文件时 TAP 报 `SKIP no tests found`，该次结果无效。改在能传递子进程输出的环境中运行上述完整套件后通过。只运行单个文件还可能触发全局 100% 覆盖率门槛，定位后应补跑完整套件。

## 如何复用

- `test/index.js`、`test/bin/`、`test/lib/cli/` 和 `smoke-tests/test/` 提供启动与进程行为样本。先分辨哪些测试真正启动子进程，哪些只替换了 JS 模块。逐例记录输入、期望和副作用。
- `test/fixtures/mock-npm.js` 配合 `tmock.js`、`mock-logs.js`、`mock-globals` 和 `mock-registry` 注入 JS 对象。此类白盒用例不能仅靠替换可执行文件迁移。保留原测试，在 vnpm 增加相同断言的模型测试或进程测试，追踪上游文件和用例名。
- `test/schemas/`、各包 `tap-snapshots/` 及 Arborist 的 fixture 是独立证据。保留原快照、目录结构、链接与失败场景。比较时只允许逐项记录的非确定性字段归一化，例如临时根路径。
- 将上游原测、Lean 测试、双实现差分、内核证明分栏报告。外部条件不足和上游原有失败都保留可复现记录。迁移进度见 [ROADMAP](../ROADMAP.md)。

## Arborist 锁格式补充

固定提交的 `workspaces/arborist/lib/shrinkwrap.js` 是锁文件实现类。其 `#filenameSet` 在普通模式列出 `package-lock.json` 与 `yarn.lock`，隐藏模式仅读 `node_modules/.package-lock.json`。`workspaces/arborist/test/shrinkwrap.js` 明确测试忽略根 `npm-shrinkwrap.json`。默认格式为 3，最高支持 4。补丁和清单扩展状态可使写回升级到 4，超过 4 抛出 `ELOCKFILEVERSION`。虚拟树入口 `lib/arborist/load-virtual.js` 在没有显式根和可用锁时报告 `ENOLOCK`。

[归档脚本](../scripts/lock_fixtures.py) 从相同 Git 对象按文件名提取清单和锁数据。94 份 `package-lock.json` 中 34 份含旧式依赖表且没有 `packages`，其余包含空依赖、冲突标记和故意破损的输入。

### 浏览器测试的隔离

`npm config get browser --no-browser --offline` 在固定版本输出 `true`，而 `--offline --no-browser` 输出 `false`。早期 `fund` 探测因此启动过系统 `xdg-open`，无法确认测试网址是否被访问。浏览器相关回归在临时 PATH 中仅提供所需的 node、sh 和受控打开程序，使用无凭据的合成地址，检查替身记录。npm 的离线配置不限制它生成的浏览器进程。

### 上游工作区原测

`python3 scripts/upstream.py workspace config libnpmversion libnpmfund arborist` 在独立导出目录逐个执行 `node . test --ignore-scripts --workspace workspaces/<name> -- --jobs=6`。按各包配置运行完整 TAP 和覆盖率检查，核对顶层文件数量、计划和退出状态。测试后检查临时树的符号链接。上游 CI 单独运行的 lint 和 postlint 另计。

Arborist 配置强制子进程使用 `LC_ALL=sk`。地区数据缺失时，`test/arborist/rebuild.js` 的 `verify dep flags in script environments` 收到 shell 警告，快照 `saved script results` 失败。不要过滤这段 stderr。系统缺少短名称时可用本机 glibc 的斯洛伐克语 UTF-8 数据，放在本仓库忽略的目录下。例如已安装 glibc 地区定义源文件时可执行以下命令。

```sh
mkdir -p .lake/build/locales
localedef --no-archive -i sk_SK -f UTF-8 "$PWD/.lake/build/locales/sk"
LOCPATH="$PWD/.lake/build/locales" LC_ALL=sk /bin/sh -c 'locale charmap'
```

本次主机为 Fedora 38，缺少字符映射及地区定义源文件。使用与系统同版本的 `glibc-langpack-sk-2.37-19.fc38.x86_64.rpm`，经 `rpmkeys --checksig` 验签，在临时目录解包 `sk_SK.utf8`，解析同版本 `C.utf8/LC_CTYPE` 链接后将完整目录复制成 `.lake/build/locales/sk`。仅向临时测试进程导出 LOCPATH。系统及上游未安装任何新文件。

以上四包命令在补齐地区数据后通过，分别为 11、8、1、60 个测试文件，各自统计范围内的语句、分支、函数与行覆盖率四项均为 100%。Arborist 按原条件跳过 2 个 Windows 路径和 1 个大小写不敏感文件系统用例，保留 MockHttpSocket 监听器数量警告。该结果仅描述固定提交的原版环境基线。

`python3 scripts/test_ports.py '' "$(command -v python3)" scripts/upstream.py workspace libnpmexec` 在同样隔离的目录禁止对外 TCP 连接，9 个文件通过，四项覆盖率均为 100%。保留原版仅限 Windows 的一项 PowerShell 跳过。vnpm 的终端、缓存锁和跨实现协作测试在 [默认差分](../scripts/differential.py) 中另计。

`python3 scripts/test_ports.py '' "$(command -v python3)" scripts/upstream.py workspace libnpmpublish` 在独立导出目录运行原版发布和撤回基线，禁止外部 TCP。2 个 TAP 文件通过，四项覆盖率均为 100%。原版对签名服务和注册表所用的模拟仍按原测执行。vnpm 发布元数据对照使用 [check_publish.py](../scripts/check_publish.py)，不把上游 TAP 记作 vnpm 通过。

### 目标图预取的观测顺序

[check_solve.py](../scripts/check_solve.py) 对两个客户端使用相同的本地注册表，每条连接只处理一次请求。服务器按 accept 顺序分派，避免两个 Python 处理线程在追加原始请求时交换次序。客户端并发配置、全部输入、请求内容和顺序断言均保留。其他套件默认继续使用多线程服务器。

首次出现于目标图用例 104，输入为 alias 依赖 npm:a@1，根 packageExtensions 给 a 增加 c@1。多线程分派的 48 次重复中，4 次记录的原版顺序为 /a、/c、/b，vnpm 为 /a、/b、/c。按接收顺序分派后，96 次相同输入的请求、完整图、文件和警告均一致。这里没有证明任意网络下的并发完成顺序。复验可运行 `python3 scripts/differential.py`，该输入仍在默认套件中。

### 长回归的独立快照

运行 `python3 scripts/differential.py` 时，不能让另一个构建在相同目录替换测试程序。一次在 check_bundles 调用 dataProbe 时遇到短暂的 FileNotFoundError。后续并行验证使用独立目录，从待提交的索引导出完整工作树，再分别运行 lake build、lake test、差分及公理检查，核对索引树和已跟踪文件不变。

以下两次失败保留原始断言和超时，在相同固定提交上单独复验。

- [pack 往返](../scripts/check_pack_cycle.py)中的临时 npm 运行 `pack ../build/s-p-1.0.0.tgz --pack-destination=../stage --ignore-scripts --json` 一次超过 40 秒。同组连续 4 轮 320 步随后全部通过。未定位超时原因。
- [信号转发](../scripts/check_signals.py)的 `run test --silent` 一次在子进程报告 READY 后向 npm 父进程发送 SIGINT，原版退出 -2 且未写 caught，vnpm 正常转发、写入 caught 并退出 42。原版 run-script-pkg.js 在 spawn 返回后才安装父进程监听器，子脚本就绪不保证该步骤已完成。相同 SIGINT 场景复验 80 次均匹配。尚未确认竞争窗口是否为此次原因。

### 前台信号与脚本就绪

标签回归的隔离目录另一次在 20 秒等候期内未等到 vnpm 退出。维持原先测试，连续运行 30 轮 12 组信号用例，得到 351 次匹配、2 次原版收到 SIGTERM 后退出 -15、7 次 vnpm 超时。Linux 进程状态显示，超时时父进程在 waitid，子 shell 在管道的 read(0)。一次性独立诊断构建在转发后记录 kill 的返回值，1200 次短时诊断中 37 次超时，37 次均返回成功。这只能确认内核接受了信号，不能证明 shell 已处理。生产实现未加入诊断代码。

[信号测试](../scripts/check_signals.py)保留 shell 程序、READY 检查、超时、信号、输出、返回状态和文件快照断言。在同一 20 秒就绪限时内额外要求子进程确实在测试管道的读取中阻塞，依赖 Linux /proc 的任务、文件描述符和 wchan 可见性。不满足条件报错。同时增加第二组 12 项，受控 Python 脚本安装退出处理器并发出 READY，父进程仍在收到 READY 后立即发信号。两组连续 30 轮共 720 次匹配。另保留全部 70 个子进程信号和退出码对照。

### 发布入口回归中的打包超时

同一[往返套件](../scripts/check_pack_cycle.py)再次遇到原版重新打包超过 40 秒，参数为 `pack ../build/p-1.0.0.tgz --pack-destination=../stage --ignore-scripts --json`。保持同一断言、超时和每轮四组并行度另跑 16 轮，1280 步均通过。诊断进程在单次原版 pack 超过 5 秒时记录等待点与文件描述符，这 16 轮均未触发。根因尚未确认。

### 本地归档测试中 Node 退出等待

原版 `pack ./a.tgz ./b.tgz --dry-run` 在一次发布来源回归中超过 40 秒。复现方法是用 [file_cases](../scripts/check_pack.py) 中该命令的压缩与未压缩两组夹具，在各自独立目录交替执行 640 次，16 个 worker，设置和比较沿用 [offline_pair](../scripts/offline_pair.py)。Node v24.21.0 默认引擎下再次出现超时。对超过 4 秒的该临时子进程读取线程栈，主线程在 `node::NodePlatform::Shutdown`、`WorkerThreadsTaskRunner::Shutdown`、`uv_thread_join` 等待。仍在的 V8Worker 位于 `ConcurrentBaselineCompiler::JobDispatcher::Run`、`BaselineCompiler::Build`、`HeapAllocator::AllocateRawWithLightRetrySlowPath`、`CollectionBarrier::AwaitCollectionBackground`。该进程直至超时未退出。早先两次往返超时没有线程栈，不能确定原因相同。

同一 Node 的 `--v8-options` 列出默认开启的 concurrent-sparkplug。仅在临时 Node 命令行关闭后台基线编译后，同一对照连续 640 和 1280 次通过。对本地包及往返测试中涉及 .tgz 的原版 pack 采用这一[启动方式](../scripts/reference.py)，不设置 NODE_OPTIONS，不修改上游文件、用例、断言、进程超时或并行度。另外每轮完整回归都用默认引擎再次核对上述两个输入，保留检测原问题的入口。该操作未修复 Node 本身的退出问题。

### 两份 diff 清单的观测顺序

身份查询的首次完整回归在 `diff_cli` 用例 214 失败。原版 `diff --diff=p@1 --diff=q@1 --json` 的清单请求被记录为 /q、/p，vnpm 为 /p、/q。两份清单在 `workspaces/libnpmdiff/lib/index.js` 内用 `Promise.all` 发起。用 [check_diff_cli.py](../scripts/check_diff_cli.py) 的 213、214、216、217 循环，每个用例 128 次，16 个 worker，多线程模拟服务器有 9 次上述逆序，按 accept 顺序分派的 512 次全部匹配。再在多线程服务器上按对端地址关联 accept 和处理线程的记录顺序，512 次中观察到 3 次逆序，都先接收 /p 再接收 /q，写入请求列表的顺序相反。原始失败保留在这次验证的临时日志中。

[注册表对照](../scripts/check_registry_cli.py) 的 `diff_cli` 与 `module_install` 采用同样的单连接单请求、按接收顺序分派的本地服务。客户端仍可并发，不排序请求，不改变输入和断言。每次原始双流、退出码、文件、含请求体和全部头字段的请求列表仍逐项比较。

## P11 隔离回归

### 实际入口

在 vnpm 根目录执行。测试、工作区和 lint 入口自动通过 [loopback.sh](../scripts/loopback.sh) 进入临时 Linux 用户和网络命名空间。只有回环网络，启动测试前收回能力。需要 `unshare`、`ip`、`setpriv` 及允许用户命名空间的内核。缺少环境会明确失败。TAP 继续使用上面说明的本地开发依赖及固定提交中的受跟踪文件。

```sh
python3 scripts/upstream.py test
python3 scripts/upstream.py --fixture-registry workspace config libnpmaccess libnpmdiff libnpmexec libnpmfund libnpmorg libnpmpack libnpmpublish libnpmsearch libnpmteam libnpmversion arborist docs mock-globals mock-registry
python3 scripts/upstream.py workspace smoke-tests
python3 scripts/upstream.py lint-all
bash scripts/loopback.sh python3 scripts/upstream.py check-docs
```

每次测试均检查原始进程状态、TAP 顶层计划和预期文件数。上游配置自带的跳过或 TODO 保持原样。TAP 成功表示固定的 JS 参考实现通过其自身测试。vnpm 还需独立验证。

| 范围 | TAP 文件 | 结果与边界 |
| --- | ---: | --- |
| 根 | 129 | 通过，四项覆盖率 100%，保留 8 项平台跳过 |
| config | 11 | 通过 |
| libnpmaccess、libnpmdiff、libnpmexec、libnpmfund、libnpmorg | 1、5、9、1、1 | 通过，保留 1 项 Windows 跳过 |
| libnpmpack、libnpmpublish、libnpmsearch、libnpmteam、libnpmversion | 1、2、1、1、8 | 通过 |
| arborist | 60 | 本地元数据服务下通过，保留两项 Windows 及一项文件系统跳过 |
| docs、mock-globals、mock-registry | 1、1、1 | 通过。mock-globals 语句 97.45%、分支 89.04%、函数 97.14%、行 97.05%。mock-registry 没有汇总覆盖率行 |
| smoke-tests | 7 | 5 个通过，2 个联网文件失败，整个命令退出非零 |
| 文档产物 | 单独构建 | 87 份 Markdown、89 份 HTML、89 份 man。使用这些产物的 vnpm 搜索 9 组及查看器 20 组通过 |

### Arborist 的未拦截请求

只设置 `npm_config_offline=true` 对测试中直接构造的 Arborist 实例不够。先前复验未强制网络隔离，不能确认是否向公网发出请求。新的 `python3 scripts/upstream.py workspace arborist` 在无外网时保留失败。`test/arborist/build-ideal-tree.js` 的 engineStrict 和两组根冲突场景在安装 Nock 拦截器之前就尝试读取元数据。第一次未能填充缓存，后续检查又报告未匹配的请求，共四个子测试失败。日志中 mock-registry 用 HTTP 显示部分未匹配请求，实际请求错误指向 HTTPS。

加 `--fixture-registry` 后，[独立服务](../scripts/upstream_registry.py)只改写发往注册表的 TLS 连接地址。保留 TLS 校验，用当前进程树内的临时证书，不安装系统证书。返回上游 `workspaces/arborist/test/fixtures/registry-mocks/content` 中 `engine-specifying-test-package` 和 `@isaacs/testing-peer-dep-conflict-chain-{a,b,c,d,e,v}` 的七份清单，根据 Accept 选择精简或完整文件，允许在临时缓存内复用。三次额外的可选批量审计收到 501。仍由原测决定安装是否应继续，服务不生成“零漏洞”响应。没有修改测试、快照、清单或断言。这是有本地服务时的结果，与无服务复现分列。

### 冒烟与自替换

保留上游单 worker 顺序。临时 PATH 中的 npm、npx 链接指向同一导出的 `bin/npm-cli.js`、`bin/npx-cli.js`。最初直接使用 `bin/npm` 时，自替换删除测试 prefix 中的 npm 后会运行 Windows 安装器用的 Bash 脚本，在当前 Node 目录查找不存在的 `node_modules/npm/bin/npm-prefix.js`。按 POSIX 全局安装结构提供两个链接后，安装、模拟发布和自替换场景通过，全局目录均为临时目录。未访问真实发布服务。

`index.js`、`install-links-package-lock-only.js`、`npm-replace-global.js`、`pack-json-output.js`、`workspace-ua.js` 通过。保留上游 `install-links=true` 的 TODO。另两个文件显式关闭模拟注册表。`large-install.js` 中带锁安装和无锁低内存安装、`proxy.js` 中的 `abbrev@1.0.4` 安装均遇到 ENETUNREACH。原退出码、断言和失败未过滤。未允许外网或执行远程包脚本。

### 凭据重定向复验

配置值阶段有一次默认差分在 [check_boundaries](../scripts/check_credentials.py) 的原版 npm 上失败。127.0.0.1 转到 localhost 后 ECONNRESET，目标本地服务未收到请求。同一份构建在原环境与独立网络各重复 96 轮，每轮比较两种跳转，384 组均通过。未查明这次连接重置的根因，原断言、超时和请求顺序检查不变。

### lint 与 postlint

运行 `node . run lint-all` 触发根及全部 16 个工作区的 lint、postlint。首次移除临时克隆的 origin 后，template-oss 无法获得仓库地址，推断默认分支为 main，要求修改 package.json 和 CI 文件。没有采纳这些改动。复验用两份 `--no-hardlinks` 临时克隆提供 Git 索引和本地远端，默认分支 latest 固定为基线提交，保留参考仓库的 release 分支名。upstream URL 只提供项目名称，Git 限定 file 协议，并在无外网的命名空间内执行。17 组全部通过，最后检查了与基线的 Git 差异。

### P11 日志的退出时序

原版 `lib/utils/log-file.js` 异步清理 `_logs`。在临时 cache 下创建六个满足规则的旧日志，执行 `get tag --logs-max=0`。一次原始 CLI 在两个删除操作完成后退出，限制为 1 和 2 时也只完成两个。进程不保证等待最后一次删除。

[日志回归](../scripts/check_trace.py)保留五种限制下未修改运行时的真实退出检查，断言删除只能从最旧文件开始且不能超过可删除数。另以 `test/fixtures/mock-npm.js` 的 `load` 等待点运行相同五组输入，通过临时 preloader 等待 `unrefPromises`，保留退出码、全部输出和文件树的精确比较。vnpm 在命令开始前完成安全清理。普通日志差分不加载此 preloader。

### P11 冒烟的回环注册表

在 vnpm 根目录运行以下命令。三次独立运行保留了 7 个文件中的全部断言，当前均预期退出非零，剩余两项失败见上文的大安装依赖。

```sh
python3 scripts/smoke.py --fixture-registry original
python3 scripts/smoke.py --fixture-registry development
python3 scripts/smoke.py --fixture-registry packed
```

仅本次测试的 user、mount 和 net 命名空间可见临时 hosts、只用 files 的主机解析、127.0.0.1:443 和测试证书。创建监听套接字后先丢弃能力，再运行构建和测试。子命令的环境由冒烟框架独立构造，Node preloader 在新环境未指定 cafile 时仅添加临时证书路径。不修改测试、命令参数或请求。服务要求一次元数据请求和一次归档请求，核对 Host、无凭据和上游已有的 SHA-1 归档摘要。缺包不会转发到公网。

首次将 cafile 写入临时包的内置 npmrc，导致原版 `test/npm-replace-global.js` 的目录断言额外看到一个 npmrc。这是 `lib/utils/reify-finish.js` 规定的全局 npm 内置配置传递。移除该注入后直接用子进程环境指明 CA，三种布局都恢复了对原始文件树的校验。

### P11 长时间回归中断

P11.10b 的摘要接口及 P11.11a 的检查器两轮独立快照在同一时间附近返回 143。稍后 P11.11b 的回放检查也遇到 143。日志中已记录 whoami 通过，后续尚未结束。进程退出与 SIGTERM 相符，来源未确认，所在 cgroup 的 memory.events 未记录 OOM。原始日志单独保留，各轮均重新从构建、单测开始执行完整差分。复跑打开 Python 无缓冲输出以记录最后完成的步骤，未改变断言、超时或范围。

### P11 审计请求的顺序

P11.10b 早期快照在 `audit_cli` 的第 779 个用例（从 0 编号）遇到两次 GET 次序不同，P11.11d 的 ABI 快照在第 799 个用例也观察到同一现象。使用原输入 `audit --maxsockets=1 --json --silent` 重复 256 次，其中原版 254 次依次请求 q、p、r，两次依次请求 p、q、r，双流、退出码和文件没有差异。服务端始终按接收顺序处理。`workspaces/arborist/lib/audit-report.js` 同时发起两组公告计算，元漏洞计算器并行读取缓存和版本文档，限制连接数不固定发起顺序。

[测试](../scripts/check_audit_cli.py)仅在同时提供 q 和 p 公告的 24 个组合中给双方设置 `UV_THREADPOOL_SIZE=1`，相同用例连续两轮各 256 和 1,024 次均通过。保留全部 828 个用例、连接数限制、原始请求的严格顺序和内容比较以及其他断言。该设置只约束测试夹具，不能保证用户环境中并行请求的相对次序。

### P11 双包离线比较

P11.10b 的另一次完整回归遇到 `diff_cli` 第 218 例（从 0 编号）。原版 `diff --diff=p@1 --diff=q@1 --diff-name-only --offline` 的两个缓存查找都失败，偶尔先报告 q 的 `ENOTCACHED`。重复原始输入 384 次中有一次先报告 q，另 383 次先报告 p。没有 HTTP 请求，按接收顺序分派的测试服务对这里没有影响。

[差分夹具](../scripts/check_diff_cli.py)只对上述用例和不带 `--diff-name-only` 的同一组合给双方设置 `UV_THREADPOOL_SIZE=1`。保留两个参数顺序、全部原始错误文本和文件比较，未修改在线用例。先单独复测 384 次，再交替运行两种形式共 1,024 次，均先报告 p。vnpm 顺序读取，原版在用户环境下仍可能先报告另一端。

### P11.12 两组并行查找

在 P11.12b 和 P11.12c.1 的独立快照中分别观察到 `diff_cli` 第 214 例在线比较、`check_solve` 第 106 例扩展可选依赖的 GET 顺序不同（从 0 编号）。沿用已有的按接收顺序处理请求的服务。保留原始日志，另从同一个提交重新执行。压力复现显示原版在连接前就可能改变次序。

- 对带和不带 `--diff-name-only` 及 `--json` 的四个在线 `diff --diff=p@1 --diff=q@1` 组合交替重复，16 个并行任务下 768 次通过，28 个并行任务下 3,072 次中有 16 次先发 GET /q，涉及全部四个组合。两种文件读取并发设置下归档请求、双流、退出码和文件相同。双方单 libuv 工作线程时两轮 768 次和 3,072 次全部通过。
- `alias@npm:a@1` 的 a 同时依赖 b 和从 `packageExtensions` 注入的可选 bad。原版 1,536 次中 17 次按 a、bad、b 请求，其余按 a、b、bad 请求，树、文件和通知一致。双方单 libuv 工作线程时 1,536 次顺序一致。
- [双包输入](../scripts/check_diff_cli.py)的六个组合（含先前的两个离线组合）和[求解器](../scripts/check_solve.py)的 63 个扩展输入单独设置 `UV_THREADPOOL_SIZE=1`。求解器全体 242 项连续八轮 1,936 对均通过。其余输入不变。全部仍比较严格的请求顺序、请求头、响应效果与文件，不排序、不去重、不重试失败断言。这些范围外仍可能受用户环境的调度影响。

P5 托管 Git 的完整快照在 `audit_cli` 第 790 例（从 0 编号）发现另一条路径。它只收到 p 的公告，分别向上检查 q 和开发依赖 r。未固定工作线程时，重复 1,280 次中原版 5 次在 p 后先请求 r，再请求 q，其余先请求 q 再请求 r。固定双方单工作线程后原输入 1,280 次和交替执行三个包含 r 的组合 1,536 次均通过。因此在[该父依赖夹具](../scripts/check_audit_cli.py)中，仅为两者同时存在的 18 组设置相同的单线程环境。仅有 q 的 `--omit=dev` 组保持原样。所有输出、文件及完整有序 HTTP 请求仍须相同。

P11.12c.1 的另一轮完整快照在 `audit_cli` 第 814 例遇到相同的父依赖竞争。此处 q 和 r 同时依赖 p，但 r 先于 q 写进锁文件，要求按 p、r、q 的顺序读取。交替复测有环和无环两例共 1,792 次，三次原版先发往 q（第 810 例两次，第 814 例一次）。双方单 libuv 工作线程时同样 1,792 次全部匹配。仅对这 12 组双父边输入设置相同环境，单链版本不变。比较仍要求精确顺序，包括与上一组夹具相反的 q、r 次序。

P11.12c.2a 后的首轮并发修正快照在第 742 例也遇到双父分支的请求次序差异，第二轮在第 791 例遇到与 790 相同的竞争。前者对应 12 组有环、无环夹具，后者对应 18 组同一父依赖夹具。原始快照按原始断言独立重跑。

### P11.12 嵌套安装超时

分支顺序快照的 [子依赖保留测试](../scripts/check_retention.py)遇到一次原版 npm `i --no-save --install-strategy=nested --ignore-scripts --no-audit --json` 进程超过 40 秒。超时异常里没有原始用例编号。用同一命令、同一组 21 种输入和同一超时交替执行 1,280 次，逐次对比两端退出、双流、缓存和项目内容，全部通过。没有捕获到进程挂起，不能将这次超时归因于早先的 Node 退出故障。未修改此测试或原版 VM 参数。

### P11.12 工作区中的双缺失路径

在脚本回滚阶段的全量差分遇到一次 `diff --workspaces --diff=./old --diff=./new --diff-name-only`。原版报缺少 old/new/package.json，vnpm 报 old/old/package.json。上游 `workspaces/libnpmdiff/lib/index.js` 通过 Promise.all 并发读取两个清单，两个路径在工作区下都不存在。保持初始条件重复四种工作区选项共 1,536 次，11 次先报第二个文件，核对原始结果，只有标准错误中的两处路径不同。两侧固定 `UV_THREADPOOL_SIZE=1` 后 1,536 次均吻合。

[差分脚本](../scripts/check_diff_cli.py)只对这四个双缺失场景和新增的反序对照固定文件工作线程，仍按字节比较两处路径。另加八个保留默认并发的同路径双缺失对照。330 组完整命令和 16 组各重复 64 次通过。默认并发下先完成哪个读取没有固定保证。

### P11.12 安装日志快照中断

移除计划和日志的首次完整快照验证在独立 Arborist 严格脚本测试以后以 143 退出。日志没有断言错误，没有确认信号来源。此轮不计入通过，在同一冻结树上重新执行构建、单测和完整差分。

### P11.12 公告缓存快照中断

非空公告计时快照先后在 packlist 数据对照和独立 Arborist ideal 计时后以 143 退出。没有断言失败，当前运行会话的内存控制组未记录 OOM。信号来源未确定。这两轮不计入通过，第三轮用同一冻结树重跑全部检查，仅为外层 Bash 记录进程退出及终止信号。

第三次公告计时快照和第一次查询诊断快照在约十分钟和二十二分钟后收到 143。第三次外层的 strace 日志只有两条正常子进程退出记录。重跑诊断时在临时目录加了一层记录信号后重新触发默认终止的父进程。它收到的 SIGTERM 带有 SI_USER，发送方 PID 等于启动该命令的 Codex 进程。此证据仅适用于这一次诊断中断。再次从相同冻结树启动，持续收集命令输出，未屏蔽信号或改变测试内容。

独立审计修复的开关探查与开发目录的链接步骤发生重叠，出现一次启动程序 FileNotFoundError。此轮不计入通过。等构建结束后重新执行开关与并发改写检查，完整差分使用各自的冻结目录。

### P11.12 审计修复与别名

标记复用的完整差分首次在 `check_arborist_labels.py` 的 names/registry-16 失败。上游强制修复已用别名安装的包时还会按本名安装另一版本，两个归档首次查询本地缓存后再下载。已按 TCP 接收顺序记录且指定单连接，24 个进程并发验证三个输出级别，默认调度仍有 57/1,152 次先请求 1.0.0 再请求 1.1.0。仅将这三条触发双归档的对照在两侧都设为 `UV_THREADPOOL_SIZE=1`，相同负载下 1,152/1,152 次先请求 1.1.0。保留原顺序、请求体、两棵文件树及 vnpm 拒绝新增依赖的全部断言。

### 工作区适配器的原测试和覆盖率

`python3 scripts/upstream.py workspace libnpmfund` 仍用于原版。单独运行 `lake build vnpm-api` 和 `python3 scripts/api_tap.py libnpmfund`，在另一份完整导出的私有网络中调用 vnpm。启动器只截获测试文件向本工作区入口发出的相对导入，检查来自原测试文件的导入记录，以及测试、夹具、快照和适配器的摘要。原版 `test/index.js` 的 SHA-256 为 `265aac334b509ce688b3db66146db6cbb162fd3a40da33d04068c924986a1463`。

首次在工作区外加载 vnpm 时测试通过，nyc 报告为空。把适配器及 Lean 程序逐字节复制到临时测试工作区后，语句、分支、函数和行分别为 85.3%、68.67%、93.33%、85.71%，原有四项 100% 门槛拒绝通过。新增两份 TAP 文件覆盖程序错误、无效帧、对象引用和工作区边界，起初漏掉嵌套数组分支，补齐后四项达到 100%。额外要求报告含已测入口和汇总数据。原有测试文件数单列，两份新增文件不能代替原文件。

程序库读取实际目录时，上游全局依赖按磁盘返回顺序插入。默认线程池下同一 funded 样例 48 次有 6 种顺序，单线程 48 次一致。把普通文件作为项目目录时，package-lock.json 和 yarn.lock 都会报 ENOTDIR，首个错误不固定。过期隐藏锁缺多个包时，assertNoNewer 并行检查，曾先报 b 而非 a。10 组过期锁选项各 110 次，在单工作线程下均先报 a。这三类用例双方均设 `UV_THREADPOOL_SIZE=1`，未过滤具体包名、事件或资产顺序。

并发对照初稿直接深比较两个返回对象，遇到独立创建的 `Symbol('trailingDependencies')` 后失败。改为同时核对符号描述、每次调用创建不同符号、全体属性描述符、顺序和引用共享。无符号结果另做直接深比较。构造并发样本时还纠正了目录尾部为 `/funded/project` 的路径，要求两轮各执行 12 次。

### 库接口 HTTP 对照

- `scripts/check_api_registry.py` 在私有网络中使用两个本机端口和模拟凭据，原始请求、响应结果及日志保存在 `.lake/build/differential/registry-http-*/http-trace.jsonl`。仅 HTTP 日志第三个参数的耗时字段替换为统一标记，通知文本中的毫秒数保留。140 组逐项对照及 32 组保护连续跑过 4 轮。
- 新增用例初稿将 `/test/-/org/example/user` 的相对跳转 `../../outside` 当成离开目录。实际目标为 `/test/-/outside`。保留原跳转，对照原版验证同凭据时可跟随，另设独立凭据时验证拒绝，并增加 `../../../../outside` 出界断言。

### Arborist 预演的重叠计时

- 两次完整差分在 `scripts/check_arborist_labels.py` 的预演 2 和 22 上失败，均为 JS 端原始的 `Repair.validate`。前者 `audit` 57,674,286 ns 加 `reify` 19,075,569 ns 大于 `bin:audit:script` 76,566,482 ns，后者 64,844,654 加 20,005,203 大于 84,634,284。两次均保留本次失败和独立重跑记录。第一组原样重复 1,024 次有两次触发同一断言。
- 固定提交的 `workspaces/arborist/lib/arborist/index.js:287–288` 在结束 audit 计时前调用 `this.reify(options)`。后者在 `lib/arborist/reify.js:119` 启动计时，再遇到第一次 await。独立给 96 个原版进程订阅 proc-log 的 time 事件，全部观察到先启动 reify 再结束 audit，重叠 744,869 至 850,810 ns。两个阶段本来就有重叠，外层还有创建 Arborist 等工作。不能把耗时不等式解释为互不重叠的证明。
- 在 Node 24.21.0 启用 `--no-lazy` 将函数解析提前，48 个保存预演按 32 轮重跑，1,536 次差分都通过。单独测量 96 次仍有 117,939 至 172,687 ns 重叠。默认差分仅给这 48 个 JS 进程使用该 VM 选项，记录实际引擎命令，另以默认引擎再跑两项发生过失败的输入。所有原有输出、HTTP、文件与时间断言保持不变。仍有调度引起原断言失败的可能。

### 组织与团队的公开库

- 运行 `python3 scripts/upstream.py workspace libnpmfund libnpmorg libnpmteam` 和 `python3 scripts/api_tap.py libnpmfund libnpmorg libnpmteam`。适配器多了桥接、请求、传输、流和包专用测试。两边独立通过，保留原有测试入口和覆盖率。首次接入时脚本局部变量遮蔽摘要函数，已修正。第一轮 org 原断言通过，覆盖率 99.22/98.91/96.61/99.72 未达标，新增针对遗漏路径的测试后两包均达标。
- 新增测试发现非缓存请求可进入 Node HTTP 层，再由离线 agent 拒绝，nock 拦截早于该 agent。现先通过相同版本 CachePolicy 预检，再保留实际 agent 保护。模拟器的损坏 gzip 产生空 Buffer，minipass-fetch 在手动重定向时也会转义尖括号。新增原始 provider 注入覆盖读取失败和未转义地址的原断言，同时在 nock 下检查两个经过转换的结果。注入的重定向体使用与网络一致的 Minipass，避免字符串体没有 resume 方法。
- 独立 319 组回环对照和 28 组保护连续运行四轮。初稿将汉字组织名的团队变更当成可发送请求，原版因 `npm-scope` 不是合法 HTTP 头值而在连接前报 TypeError。保留四项原输入并分别加上合法头值、团队名仍为汉字的成功请求。仅实际 HTTP 耗时字段统一，原始记录在 `.lake/build/differential/membership-live-*/membership.jsonl`。
- 给预演添加引擎记录时，独立的 workspace 对照分支第一次误用了 registry_pair 的局部变量 `cli`，导致 `NameError`。两份含该行的完整差分记录保留。已改为实际运行的 `command`，重新验证工作区、标签和完整差分。

### 失败修复中的两条响应日志

- 一次 HTTP 库相关改动的全量回归在 `scripts/check_arborist_repair_errors.py` 第 183 项失败。模拟 `audit --fix --max-sockets=1 --force --dangerously-allow-all-scripts --loglevel=info --install-strategy=linked --foreground-scripts` 的受控根 dependencies 钩子退出 7。两端都按第二次审计 POST、归档 GET 的顺序发出请求，但原版在 GET 后才打印 POST 响应。退出码、脚本、快照、HTTP 和其余行相同。
- 同一输入重跑 1,024 次有 7 次倒序，仅设置单个 libuv 工作线程则有 9 次。两端的归档响应各加 25 ms 模拟传输延迟，1,024 次逐行比较均通过。给 24 个 linked 且为 info 级别的脚本失败案例使用这个服务时序，原有 224 项的全部比较与 27 项保护断言不变。
- 另外保留 24 项无延迟实测，逐一核对错误栈、退出码、stdout、文件、完整请求序列和 POST 内容。stderr 记录整段原文并逐行核对两种到达顺序，只能是两条相邻的最终响应日志。两个套件独立计数，任意一项失败都会中止差分。

### 搜索库返回的数组

- 首次检查误把 4 条结果视为只有 4 个可枚举键。固定版本的 Minipass.collect 还在数组上建立自有属性 `dataLength`，对象模式下值为 0。现在同时断言数组长度为 4，按顺序有索引 0 到 3 和 `dataLength` 五个键，并检查数值、可配置和可写标志。所有公共库对照也增加数组长度比较。回跑 557 组解析、660 组搜索、319 组组织团队与 820 组权限对照及各自保护用例通过。

### 两处重叠的再现记录

- 接入权限库时，保存标签的预演 4 在原版 Node 使用 `--no-lazy` 时仍出现 `audit` 与 `reify` 之和比 `bin:audit:script` 多 697,538 ns。相同快照的另一次全量回归在 `scripts/check_arborist_fix.py` 的用例 156 以默认 VM 多 37,717 ns。两条输入用提前解析的 VM 各跑 512 次，1023 次通过，一次预演 4 多 142,680 ns。另各 48 次观察开始和结束事件，96 次均出现重叠，范围 120,430 至 211,734 ns。保留原断言与独立失败记录，VM 选项无法消除调度差异。
- 搜索库的首轮全量回归在失败修复 101 观察到普通布局中的脚本错误前，第二次审计 POST 的响应日志落在归档 GET 日志之后。两边请求本身、HTTP 顺序、文件、脚本失败与回滚一致。重复 1,024 次复现一次，在两端都延迟 25 ms 回送归档后 1,024 次通过。原 224 组严格检查保留，为 24 个普通布局的 info 脚本用例采用与 linked 相同的服务时序。另加 24 个无延迟用例，逐行检查 POST 位于缓存观察前、缓存与归档间或归档后，其余行及全部 HTTP 不得变化。

### 版本库的 TAP 导入和覆盖率

- 运行 `python3 scripts/upstream.py workspace libnpmversion` 验证 8 个原文件。单独运行 `python3 scripts/api_tap.py libnpmversion`，在导出树中按测试文件定位目标。原始 require-inject 解析的本地模块、Git、脚本和消息依赖对应到适配器模块，保持其注入和恢复缓存的行为。校验 9 次导入，其中 version.js 两次。额外测试包含实际脚本、信号、文件竞态和本地 Git。
- 首次新增 Git 路径错误断言误以为 `git add nonexistent` 返回缺失引用错误。实测原版的 add 返回 128 和 GitUnknownError，`git ls-files --error-unmatch nonexistent` 返回 1 和 GitPathspecError。保留前一输入，加入后一输入，分别精确核对错误信息、退出码和 stderr。
- 测试全通过后 TAP 曾报告 0 覆盖率。原版 `map.js` 将 test 文件映射到 lib 目录。适配器运行时用[扩展映射](../scripts/js/api-coverage.cjs)调用原函数，保留每条原映射并加入对应适配器和共享文件。校验每个文件的范围和映射摘要。实测 17 个 JS 文件的语句、分支、函数、行覆盖均为 100%。这不衡量 Lean 覆盖率或形式验证程度。

### 版本与归档库回归期间的 Arborist 并行计时

- 原版 `workspaces/arborist/lib/arborist/index.js` 的 audit 在 timeEnd 前调用 reify。默认 Node 模式下，本轮标签用例 161 以及修复用例 93、198、18 分别出现先前的计时和断言失败。两段相加比外层多 529,044、2,574,560、479,574 和 129,745 ns。程序和测试快照保留原断言分别复跑。
- [独立时钟观察](../scripts/check_arborist_overlap.py)在额外原版进程中用 [time 事件订阅](../scripts/js/audit-clock.cjs)记录起止，未改时钟。对上述输入和修复 156 共 5 组分别使用正常和提前解析的 Node。10 次均出现 `start audit → start reify → end audit → end reify`，重叠分别为 477,105 至 1,029,205 和 117,772 至 149,649 ns。这些运行只检查原版，不能记作替代库通过。
- 保留 [334 个修复](../scripts/check_arborist_fix.py)和 [192 个标签](../scripts/check_arborist_labels.py)对照及全部时间、文件和请求断言。在其中的预演或仅写锁且显示计时或写日志时，对 JS 进程使用 `--no-lazy`，实测涉及 106 和 64 条输入。新增默认引擎复查修复 18、93、156、198，标签 161 和先前的保存预演 4，保留原有预演 2、22 的默认对照。全部通过。调度差异仍可能触发该断言。
- 另一次回归在修复失败 90 的 linked 日志中，原版归档 GET 与 `reifyNode:node_modules/p` 结束的先后发生变化。相同用例在原有和延迟归档响应 25 ms 的服务上各复跑 1,024 次均未重现。保留首次失败结论，未改这一断言或原有响应时序。

- 后续二进制接口快照（加入独立时钟检查之前）在原版标签用例 53 观察到同一断言多 300,532 ns，默认 Node 模式。保留记录及全部原断言，在同一快照上重跑。

### 父进程的前台信号监听时机

- 阻塞脚本的 `run test --silent` 在一次全量回归中收到 SIGINT，trap 约定退出 0。原版退出 -2，未写 caught，vnpm 写 caught 和 post 并退出 0。单独重复 768 次有 1 次同样差异。最初临时命令给 vnpm 一侧误传了二进制目录，768 次子进程都没能就绪，这一批不计入对照。
- 仅在临时导出运行 `strace -f -ttt -e trace=rt_sigaction,kill -e signal=SIGINT`，144 次均通过。原版切到带 SA_RESTART 的处理器到接收信号间隔 9.075 至 156.491 ms，跟踪开销可能改变顺序。另以临时 Node 预加载在 `process.on('SIGINT', handleSignal)` 返回后记录单调时刻，Python 在发送前读父进程的 wchan 和 syscall。2,048 次中 6 次原版 -2，均无注册完成记录且父进程仍在运行。其余 2,042 次均在记录之后发送并通过。该观察与 `@npmcli/run-script/lib/run-script-pkg.js` 先创建子进程后注册处理器的顺序一致，不能复原最初失败的精确时序。
- [阻塞场景](../scripts/check_signals.py)仍要求子 shell 在指定管道等待输入，且同一 20 秒内启动它的线程必须进入 libuv 的 epoll 等待或 waitid。额外条件依赖 Linux 公开的内核等待点，不满足时失败。即时发信号的 12 项、脚本、退出状态、输出与文件断言全部保留。带记录复验 2,304 次均在监听注册后通过。撤下探针，12 项阻塞和 12 项即时发送各重复 50 次全部匹配，再跑完整信号套件的 70+12+12 项通过。

### 工作区适配回归记录

- 版本库和审计计时各有一次全量快照检查以 143 退出，停在 owner 和发布 OTP 用例之后。两个外层观察进程记录的 SIGTERM 均来自启动它的 Codex 父进程，内存控制组 OOM 计数为 0。这两轮不计入通过，分别保留冻结树重跑。
- 脚本日志计时的另一轮全量检查在独立审计修复第 94 项失败。原版 audit 与 reify 两段相加 71,611,869 ns，超出 bin:audit:script 的 71,582,128 ns。保留原计时断言及前述两种 Node 调度控制，重跑同一冻结树。

### 本地归档的流失败与临时文件

- [文件打包](../scripts/js/pack-file.cjs)的全套快照第一次在第 122 项失败。双方都报 EBADSIZE。原版 `cacache/tmp` 里留下一个随机目录和实际包清单。临时导出独立复验四种失败各 1,024 次，大小不符有 52 次留清单，其中两次还有 bin.js，摘要不符共 3,072 次有一次留清单。
- 在同样的 4,096 次复验中，子进程使用 `UV_THREADPOOL_SIZE=1` 时没有这些残留。只把 32 个首次解包时会拒绝流的对照放到这样的子进程，两侧仍按完全相同的文件、权限、内容、响应和日志断言。其余对照的执行环境不变。另在默认线程池重做 32 对，逐一核对原版剩余目录的结构、权限及各文件的原始字节，要求 vnpm 在临时目录下没有文件。

### 远端归档的 HTTP 头

- 同范围重定向时原版通过 Headers 迭代器继承小写、排序后的头，还包括代理添加的 connection。最初单次取包第 297 项发现相同值但次序与大小写不同。现在先校验地址与凭据，再按前一请求的代理策略重建头。保留 301、302、303、307、308 的逐项比较。
- 首轮组织库适配 TAP 在重定向未结束。上游 `scripts/disable-agent-for-tests.js` 强制 getAgent 返回 false，实际的连接策略为 close。改用固定依赖选择的实际代理后所有断言通过，首次分支覆盖仍只有 99.65%。另加保持连接的隔离提供者测试，初版响应没有可恢复的流，修正为 Minipass 后 6 文件四项 100%。同时用真实的两个回环服务器对照保持连接、显式 Connection 和关闭代理。

### 实际写盘修复和重叠计时

- 版本库、目录钩子、信号用例各自的回归，在原版标签 97、修复 6、修复 24 分别遇到计时和超过外层 300,387、1,181,751、1,056,206 ns。前两项使用默认 Node，最后一项已用 `--no-lazy`。写盘时也能发生，不限于预演。
- 在独立导出中复跑修复 6、24、94 和标签 97、161。每种设置 560 对，默认模式遇到两次。只提前解析时均通过，提前解析并设置堆初始大小有一次，再加 `--single-threaded` 时均通过。取消堆大小设置，每种 1,280 对，只提前解析时修复 24 一次超出 650,172 ns，两项 V8 开关并用时均通过。两项并用依然在 48 组预演的第 46 项出现过一次，超出 983,519 ns。
- 对 334 项修复中的 176 项、192 项标签中的 96 项以及另 48 项预演，原版在输出计时或写日志时同时提前解析和关闭 V8 后台任务。不改 libuv、真实时钟、日志、计时断言、原测试数量或并发 HTTP。另用默认 Node 对 7 项修复、2 项标签、4 项预演做同强度检查。额外观察 9 个输入在两种模式下的真实事件顺序。嵌套的 audit 和 reify 仍有重叠，不能保证每次耗时之和都小于外层耗时。

### 远端打包与信号回归进程

- 信号、归档文件、远端请求和计时四次全量回归分两组启动。两组外层进程都以 143 退出，最后的日志时间相差 3 秒，分别停在 link、Git 和 JS 注册表用例。内部观察器均未收到可记录的结束信号，无法从这四个日志确定发送进程。保留日志与原始断言，四次均不计通过。按相同 Git 树重跑，另外观察外层启动进程的状态。

### 打包钩子与版本签名回归

- 打包钩子树仍使用只观察读取管道的旧等待方式。第二次全量回归的 `test --json` 用例，向父进程送 SIGINT 后原版在 READY 后以信号退出，未写入 caught，vnpm 依约捕获后以 42 退出。保留这一失败。用同一二进制与独立基线，对该输入分别使用旧等待和同时观察父线程的新等待，各 256 次均匹配，未在这批样本重现。
- 文件打包与计时树的回归又在原版标签 77、修复 305 遇到 audit 与 reify 的和超过外层，分别多 536,936 ns 与 1,064,076 ns。前者只提前解析，后者还关闭了 V8 后台任务。这些输出仍作失败保留，按同一树重跑，计时检查不变。

### 库与命令的同名测试入口

- 注册表打包库和原 CLI 差分函数最初同名。后导入的单参数函数遮蔽四参数函数。用调用签名绑定复现了 CLI 入口的参数过多错误，两次已启动的旧树不作通过。未提交的注册表、签名和来源证明阶段在各自完整树上修正库函数及两处引用，未改动任何用例或预期。
- 逐一绑定 288 个直接调用，单独运行两套测试。库的 396 组、7 个差异和 4 个保护测试以及命令的 255 组、36 个时间边界、10 项独立检查和 54 组 Git 结果均通过。Git 中 4 组按既有规则确认原版未清理临时目录。
- 默认入口在创建测试项目之前检查顶层 check_ 名字和直接调用的参数。另在内存中恢复重复绑定、给库多传三个参数、给 CLI 少传三个参数，三种输入均触发失败。此检查不替代运行任何套件。

### 托管 Git 接口验证期间的重叠计时

- 目录钩子与文件包两棵树使用 `--no-lazy`，在标签第 69、129 项出现同一类原版计时断言失败。分别多 1,024,701 ns 和 954,890 ns。在这两棵树中还没有关闭 V8 后台任务。保留失败和原始计时，按原树复跑。

- V8 时钟阶段在标签预览第 4 项的默认 VM 对照中多出 477,543 ns。旧签名树的预览第 3 项加两项 VM 参数后仍多出 329,243 ns。后者在运行到入口重名问题之前失败。这两次均未计作通过。

### 归档库循环链接快照

- 注册表打包库更正入口后的首轮在本地存储保护测试中失败，Node 递归读取目录后，逐项 lstat 遇到 ELOOP。该夹具在目标文件夹中放置一个指向自身的目录链接、一个普通文件及其文件链接。在 Linux 上解析到 40 层后仍可列出这三项，第 41 次跟随链接应失败。应观察到 123 个相对路径。
- 独立运行 2,048 轮，默认递归读取 7 轮 ELOOP，另 3 轮清单不全。请求 Dirent 的对照也有 1 轮 ELOOP 和 1 轮缺项。逐层读取、仍将完整长路径交给 lstat 时，也在第 270 轮触发 ELOOP。
- 现在逐级检查每个链接的真实目标和隔离边界，沿物理父目录取 lstat、内容和链接文本，按原相对路径排序保留全部别名与模式。另逐一检查 41 层的完整路径跟随链接确实报 ELOOP，并断言上述夹具的 123 个键。相同的 2,048 轮全部返回完整清单。

### 目录钩子回归中的虚拟机计时

- 目录钩子树再次运行到原版标签预览第 18 项时，`audit` 40,520,582 ns 与 `reify` 9,749,265 ns 合计超过 `bin:audit:script` 50,007,834 ns 共 262,013 ns。该树仅使用 `--no-lazy`，没有修改过计时断言。

- 保留的注册表库旧树已在 CLI 调用实际触发 `TypeError: check_pack_registry() takes 1 positional argument but 4 were given`，其余未运行的部分未算通过。修正入口的树独立验证。

- 注册表库更正入口和循环快照复测期间，前者在标签第 149 项加两项 VM 选项时 `audit` 28,807,308 ns 加 `reify` 11,704,686 ns，超过外层 40,134,659 ns 共 377,335 ns，仍按同一份完整代码复跑。

- 注册表库和托管浅克隆树原始回归在原版 JS 的标签第 105 项、修复第 225 项发生既有的时间区间重叠。前者 28,560,827 + 11,281,924 − 39,830,523 = 12,228 ns，后者 62,980,315 + 18,006,776 − 78,232,669 = 2,754,422 ns。二者均已使用 `--no-lazy --single-threaded`。仍保留原断言和未加 VM 参数的对照。

### libnpmpack 接口回放

- `python3 scripts/api_tap.py libnpmpack` 在临时副本内加载开发入口，保留原测试及全部快照。原版单测只导入一次，运行器核验 16 个测试及 fixture 文件的摘要。新增文件覆盖临时 Git 仓库、文件模式、缓存、跨源请求、签名和来源证明。仅在额外用例中通过 [局部注入](../scripts/js/tap-inject.cjs) 构造损坏的内部回执，每次加载立即还原依赖。成功路径使用本地临时签名、原版测试包和临时 TUF 库，Sigstore 运行时复制前后核对摘要。没有请求线上服务。
- 早期补充用例中，`node . test --ignore-scripts` 导致安装子进程继承 `npm_config_ignore_scripts=true`，普通准备与循环保护均保留打包钩子一次，原预期二者摘要不同的断言失败。测试分开核对继承状态与显式开启的受控脚本，后者核对两次与一次及摘要差异。增加六组继承环境的原版差分。另两处补充用例将取包定位结果的错误字段、非严格校验的凭据传给严格接口，均先收到 `EAPIPROTOCOL`。保留这两项拒绝并分别用正确字段和开启验证的凭据检查后续路径。
- 最终 `python3 scripts/api_tap.py libnpmfund libnpmorg libnpmteam libnpmaccess libnpmsearch libnpmversion libnpmpack` 通过，依次为 3、6、6、5、5、12、12 个文件。四个覆盖率阈值维持 100%。

- Git 准备授权范围修订的第一轮全量回归，原版 JS 在修复第 4 项又触及计时断言。`audit` 为 101,511,052 ns，`reify` 为 62,847,989 ns，外层 164,283,290 ns，合计超出 75,751 ns。使用 `--no-lazy --single-threaded` 仍可能重叠。保留原断言，按同一份代码复跑。

### 比较库接入时的计时复现

- 证明清点、Git 准备、打包入口、打包覆盖、比较格式五份独立代码的全量测试先后遇到原版 JS 计时断言。依次为默认 VM 的修复第 6 项（超出 131,817 ns）、时钟记录中的标签第 161 项（417,925 ns）、标签第 75 和 117 项（274,632 与 165,340 ns）、预览第 39 项（294,068 ns）。标签第 161 项在 `--no-lazy --single-threaded` 下 `reify` 开始比 `audit` 结束早 1,047,168 ns。保留失败和全部断言，按各自原树重新运行。
- 临时回放选取修复 4、6、24 和标签 75、117、161 六项。12 个工作进程使用上述两个 VM 选项。1,536 次中默认调度失败 2/768，限制在四个 CPU 后失败 3/768。以 `PerformanceObserver` 记录的 2,304 次中，常规堆失败 3/1,152，扩大初始堆失败 4/1,152，未观察到这 7 例重叠区间内启动 GC。另 1,152 次读取主线程 `/proc/thread-self/schedstat`，唯一失败的重叠区间为 845,046 ns，无新增调度等待。三次实验均报失败。探针本身也影响时间，证据不足以确定根因。未改测试计时、不加容差。
- 取包补测最初按 `error.code` 读取已序列化的对象，原始记录实际为 `error.own.code`，改为检查记录中确切的 `EINTEGRITY` 和 `EDIFFSOURCE`。拆分共享准备逻辑后，打包库第一次回放缺前台执行分支，增加受控脚本断言 `npm_package_resolved` 并恢复 32 个 JS 文件四项覆盖率 100%。

### libnpmdiff 公共入口对照

- 混合目录与网络来源的第 151 组首次回放中，原版先记录第二个 HTTP 响应、后记录目录 `packumentCache`，vnpm 顺序相反。双方补丁相同。使用同一个本地服务让第二次 GET 等到目录构造事件，逐项断言两个 HTTP 事件之间存在目录事件，并保留对事件数组的严格比较。另增 8 组反向调度，目录通过受控的 `prepare` 等待第二个 HTTP 事件，断言相反次序并检查标记。服务未收到指定事件时测试超时失败。未假定自然竞争时的先后。
- 带缓存的混合来源同时写出 `make-fetch-happen:request-cache:` 和 `pacote:tarball:` 索引。首次使用单类检查在第 152 组失败。现按桶的首条键选择校验器，逐条核对类型、原始 JSON、校验和、时间边界。保留所有文件，只在记录原始数据后规范化时间。
- 来源授权和 Git 准备脚本两份独立树的第二轮全量测试又遇到原版 JS 的计时重叠。修复第 3 项超出 168,946 ns，标签第 53 项超出 10,391 ns。按相同树和原断言重新执行。
- 双包比较首轮完整回归中，原版遇到 `[right, 3]` 会在解析第二个参数时先失败。脚本重建项目时，首个目录尚有待完成的 `package.json` 读取，随后产生未处理的 ENOENT。现在保留 Promise 拒绝时的完整记录，双方都在失败后等待读文件和子进程完成（10 秒硬上限），再次核对文件树与此前完全相同后才重建目录。所有 201 组、3 组差异和 10 组防护复测通过。

### libnpmdiff 接入原版 TAP

- 运行 `python3 scripts/api_tap.py libnpmdiff`。原版 5 个测试按文件加载相应的实现。仅 `test/tarball.js` 通过 `pacote.tarball = …` 注入测试替身，映射到同一个 vnpm 取包对象，核验这一处额外导入。`test/untar.js` 仍通过原版 pacote 读 fixture。原测和快照保持不变。
- 第一次执行暴露 `format-diff.js` 二进制快照失败，传入两个不同的空 Buffer，旧协议错误拒绝。另有补充打包用例缺少 `git-test.tgz`，nock 14 将 HTTPS 识别为端口 80 而拒绝。仅在临时副本加入打包原测的 Git 文件并比对摘要，仅补充用例按打包库方式预加载原版 `disable-agent-for-tests.js`。第二次断言全过，覆盖率 98.33/97.87/97.42/98.33 仍失败。增加远程、Git、注册表、错误与对象身份测试后，17 个文件均过，四项为 100%。8 个库联跑也通过。此覆盖率只涉及加载的 JS 文件。
- 原版 Arborist 另用 7 个既有时序样本交替测试 V8 模式。关闭 Maglev、TurboFan 后，关闭 Sparkplug 和始终启用 Sparkplug 各 1,792 次未超界。扩大对照后，在 `--no-lazy --single-threaded` 下常规模式 3,584 次中超界 1 次，额外关闭三种编译器 3,584 次中超界 2 次，实验返回失败。没有据此更改回归的 VM 配置，原断言保持不变。

### 发布库撤回与差分失败路径

- 作用域元数据路径与默认 registry 不同时，原版 `libnpmpublish/lib/unpublish.js` 对归档路径按默认配置的路径长度切片。第 327 组最初在 `/mock/` 与 `/nested/` 的组合失败，原版 DELETE 路径多出 `d/`。新增两个错位组合的分项比较，断言原版切片结果、vnpm 常规包路径、其余请求和日志字段。保留两边一致配置的逐字比较。其他差异覆盖缺少版本表、跨包路径、二次读取不确认、重定向、离线和预览。原版 `?write=true` 可能重开联网，直接库调用的 `dryRun` 也可能发写请求。测试均在无外网命名空间。
- 比较库目录复用修订后，单独将四组一侧报错的输入分别重复 256 次，共 1,024 对。保留失败报告及之后的文件树不变检查，全部通过。共享 registry 重定向保护另验八库 66 个 TAP 文件。

### 发布库请求与 audit fix 超时复查

- Git 归档回退修订的整套回归中，原版 npm 在 40 秒内未完成 `audit fix --maxsockets=1 --ignore-scripts --color=always --dry-run --force`。按相同限制分别重复 `scripts/check_audit_fix.py` 中匹配的 14 组各 128 次，1,792 组退出状态、双流、文件、HTTP 均相同。没有确认这次超时的成因。整套重新运行。
- 直接调用发布库首次比较 400 时发现错误对象 pkgid 缺少版本。改用原始解析规格后增加 16 个 409 响应。第 331 对在无包名的暂存请求上发现原版实际发送 `POST /mock/-/stage/package/undefined`，归档可为空。保留 vnpm 零请求断言，对 5 种空名称分别增加空字节与正常归档的原版写请求对照。普通发布时原版同样拒绝这些名称。
- 仅向测试命名空间内的临时服务发送合成请求。原版库的 dryRun 和 offline 各自单独设置时，PUT 和暂存 POST 均能发出。测试明确区分原版 201 与 vnpm 的 EDRYRUN 或 ENOTCACHED。所有失败保留实际请求记录与原始日志。

### 发布库文件来源

- 直接 JS 使用 `scripts/sigstore_runtime.py` 生成的同一份 5.0.0 闭包。文件读取、包摘要、DSSE、主体、附件与外部验证的边界见 [ROADMAP](../ROADMAP.md)。测试中的签名仓库、根及缓存均仅对临时进程有效，真实 SDK 使用原始 3 个签名包与原版信任材料。原发布 TAP 验证成功的路径使用了替换的 `sigstore.verify`，单独以真实 SDK 验证该样本，两边均报 TIMESTAMP_ERROR。
- [模拟文件验证](../scripts/js/pub-files.cjs)中的校验器分别拒绝、替换文件、改写调用方的 Buffer 或改写传入校验器的对象。原版最后一种行为会上传被改的对象。vnpm 上传最初交付校验器的快照。已保留独立的失败传播、异步顺序和零请求断言。

### 发布库原测适配

- 原版 `test/publish.js` 使用 libtap 的 `MockedModule`，新运行器在限定文件中处理入口与 mock 依赖的解析，记录真正加载的模块。第一次两个原测文件通过，新增的跨域重定向用例错误预期同域诊断，覆盖 96.71/92.85/96.2/97.07。保留原始请求，分别验证凭据范围拒绝和同域固定地址拒绝。第二次所有断言通过，分支 99.75% 仍失败。加入默认空二进制帧拒绝检查后，四项均达 100%。另验九库一起运行。
- Git 归档格式版的第二次全量与 Buffer 身份版第一次全量，原版 JS 标签第 147 和 17 项计时超出 360,615 ns 和 126,404 ns。两次使用 `--no-lazy --single-threaded`。独立进程所录 audit/reify 先后关系在这些运行中仍有重叠风险，保留原断言和默认引擎对照，重新执行各自完整套件。

- P11.12d.6b.2 的全量运行 p11apiPubProof 在原 JS 的 Arborist labels preview 第 8 例再次命中计时重叠。audit 为 42,086,170 ns，reify 为 15,577,726 ns，总计时 57,649,642 ns，差 14,254 ns。仍使用原断言和完整套件，按同一 Git 树重新运行。

- p11apiGitFormatBB 同样在原版 labels 第 73 例命中上述断言，32,039,229 与 22,735,223 纳秒之和比 54,702,964 纳秒多 71,488。记录第三次失败并保留断言，不将单独的事件观测算作通过。

- p11apiDiffBufferB 原版 audit fix 第 204 例两项计时 29,409,574 与 21,969,394 纳秒，总计时 51,370,642 纳秒，相差 8,326。保留失败和完整比较。

- p11apiGitFormatBBB 原版 labels 第 49 例的 audit 与 reify 分别用时 37,436,605 与 28,251,534 ns，两者之和比总计时 65,256,073 ns 多 432,066 ns。p11apiPubProofB 原版 audit fix 第 213 例的 29,181,866 与 12,799,354 ns 之和比总计时 41,874,955 ns 多 106,265 ns。保留两次失败和原始断言，再跑完整套件。

- p11apiExecLookup 的选版第 262 例，原版的 reify:save 行排在 POST 回包和 packumentCache 未命中之后，vnpm 在 POST 回包之前。原版并发保存和审计。对原参数、请求与完整日志重跑 1,024 对均一致，未能稳定重现。p11apiExecPolicy 的原版 audit fix 第 247 例两段计时之和比 63,610,878 ns 多 293,865 ns。保留两次失败，按原比较重跑。

- p11apiGitFormatBBBB 再次命中原版 labels 第 3 例的计时重叠，29,148,545 与 11,672,207 ns 之和比外层 39,958,750 ns 多 862,002 ns。原始断言未改，继续按同一冻结版本完整重跑。

- p11apiDiffBufferBB 原版 labels 第 29 例的两段 28,719,612 和 10,844,938 ns 比外层 39,395,766 ns 多 168,784 ns。保留计时断言、原日志及完整重跑结果。

- p11apiGitFormatBBBBB 的原版 labels 第 81 例仍重叠，28,611,540 加 11,048,135 ns 比外层 39,582,041 ns 多 77,634 ns。保留完整诊断。
- 同进程重建 exec 缓存时，原版 bin-links 的进程级集合（[对照](../scripts/js/exec-reify.cjs)）在目录已重建后仍记得旧的 .bin 目标。首次复现于 execReifyB 的第 2 次调用。后续对照给各独立用例使用各自路径，另在同一进程同一路径清空后重建，断言原版只缺 .bin 及链接，vnpm 重新创建。两边都保留第二次调用和完整文件比较。

- p11apiBroker 原版 audit fix 第 21 例计时 26,557,729 与 12,097,803 ns 之和超过外层 38,484,905 ns 共 170,627 ns。计时断言不变。
- 首次 reifyRecheck 在 exec_registry 第 294 例发现额外归档检查误拒了双方都未标记、实际不入队的安装脚本。改为在归档明确给出 hasInstallScript 时追加复审。原有 304 组逐项比较不变，增加库入口的双未标记对照，保留归档单方标记的拒绝和回滚检查。

- p11apiExecLookupB 与 p11apiExecPolicyB 在原版 labels 的第 61、113 例计时分别多 74,312 和 391,718 ns，保留原断言重跑。p11apiExecRun 的 tarWriter 数据探针在 Node 读取本地目录归档时触及 40 秒。没有调整原超时和数据规模。

- p11apiExecRun 的归档超时在独立临时目录重跑 96 轮未重现。每轮深路径组 1 例和普通组 65 例均按 40 秒限制逐字节通过，6,336 个输入。原因未定。p11apiExecSolve 的原版 labels 第 117 例计时多出 68,798 ns。p11cacheHooks 原版 audit fix 第 240 例多 237,352 ns。保留全部失败。
- execTapNineA 的九次逐文件调用虽均正常退出，只记录到 97 次替换。execTapA 完整覆盖检查发现原版 lib 目录命中，并且 registry.js 在 30 秒超时。execTapTrace 保留 t.mock 的真实加载记录，发现 prompt.js 切换工作目录后调用方未命中 Module._cache，导致 defaults 那一次实际走了原实现。上述结果均不算 vnpm 套件通过。对该文件、无父模块且请求 ../../../lib/index.js 的调用明确映射，遇到原版 lib 加载直接报错。execTapTraceB 验证 98 次适配加载，registry.js 耗时 23.13 秒，覆盖仍不足（94.28 / 91.52 / 92.28 / 94.54），继续补测。

### 执行库的适配器原测

- `python3 scripts/api_tap.py libnpmexec` 在独立导出中执行。保留原版 9 个文件、原始超时、mock、覆盖率门槛和平台条件。[加载检查](../scripts/js/exec-tap.cjs)区分测试夹具的模拟键与真实依赖，仅替换对应调用，若执行原版 lib 目录下的文件就报错。prompt.js 更改目录导致 libtap 无父模块时，仍按测试路径及完整请求字符串校验。9 个文件按名分别记录 1、1、1、19、12、35、27、1、1 次加载。运行器逐项核对 98 次记录和 29 份源文件摘要。
- execTapB 的附加锁测试在只有解除引用的定时器时提前结束。补充独立限时并验证退出处理器寿命。execTapC、D 通过断言，分支覆盖率为 96.29%、98.42%。execTapE 已覆盖所有分支，但新增断言把 tap 16 的 rejects 返回值当成了错误本身。现有断言分别验证拒绝的错误码和同一 Promise 拒绝时给出的对象身份。execTapF 在保持原版 30 秒超时的条件下通过，registry.js 用时 18,972.89 毫秒。有 1 项上游 PowerShell 平台条件未在 Linux 执行。

- p11apiExecPolicyBB 的原版 audit fix 第 150 例计时合计超过外层 218,930 ns。p11apiExecReify 的原版 labels 第 105 例超过 292,372 ns。保留原断言，按原快照重跑。

- p11apiExecSolveB 的原版 labels 第 109 例和 p11apiCalls 的原版 labels preview 第 47 例合计各超出外层 20,029 和 44,048 ns，保留计时断言。

- p11apiExecTap、p11mask、p11apiConfigField、p11apiConfigStore 的原版 labels 第 33 例、preview 第 18 例、第 11 例和第 57 例计时之和分别超过外层 3,044,311、43,819、4,845,474 和 3,601 ns。保留原始事件和时长约束，失败快照独立重跑。

- p11apiConfigEnv 原版 audit fix 第 247 例计时合计超出外层 141,140 ns。保留计时约束和原始快照。

- p11apiConfigCredential 原版 labels preview 第 7 例合计超出外层 677,276 ns，保留原时长约束。

### 配置工作区的 JS 调用边界

- `python3 scripts/api_tap.py config` 在隔离导出中运行 11 个原测文件和 6 个补充文件。[加载适配](../scripts/js/config-tap.cjs)只定向原测请求和 ci-info 模拟键，保留 libtap 的独立模块和缓存。独立运行原版按文件记录 195 次首次加载（定义模块重复加载 173 次），vnpm 按文件逐次核对，并阻止原库 lib 路径参与实现。原测试、快照和额外夹具在运行前后核对摘要。
- cfgTapA 的 set-envs 比较发现私有 node-gyp 路径不同，cafile 的读取故障还提前作用于依赖校验。完整性校验现读取真实内建 fs，业务文件读取继续使用可注入的 fs。cfgTapB 的先决条件发现原版开发树比固定提交的 106 个 node-gyp 文件多 CHANGELOG.md、README.md 和 gyp/docs/README.md，106 个同名文件全相同。临时工作区为测试与实现链接同一份固定包，运行前后检查开发树和固定包，保留原 require.resolve 和错误测试。
- cfgTapC 断言通过但分支只有 93.09%。cfgTapD 为 99.87%，补上等长且内容相同的数组测试。cfgTapE 与 11 库联合验证均达到 100% 四项 JS 覆盖率，所有测试超时保持不变。脚本 `scripts/config_runtime.py` 和 `scripts/child_runtime.py` 准备开发库的锁定依赖，差分入口也会自动准备。
- p11apiConfigSave 的上游 labels 第 7 例与 p11apiConfigCatalog 的上游 audit fix 第 153 例计时合计分别超出外层 196,107 和 52,347 ns。保留独立失败记录和原断言。
- 进程监测记录到 Codex 父进程给验证组发送 SIGTERM。p11apiExecRunB、p11apiBrokerB，以及 p11apiExecTapB、p11maskB、p11apiConfigFieldB、p11apiConfigStoreB、p11apiExecRunBB、p11apiBrokerBB、p11apiConfigEnvB、p11apiConfigCredentialB 和这八份各自下一次重跑、p11apiConfigDefinition、p11apiConfigHelp 均无完整结果。中止批次不用作通过证据。

- p11apiConfigAuth 的深路径 tarWriter 第一个进程触及 40 秒超时，未开始普通路径组。退出位置为原版 Node 本地目录归档，保留超时和全部输入。对照脚本异步提交该探针，后续收取结果时才报告异常。原版及 vnpm 测试均未删减。

- p11apiConfigAuthB 的 tarWriter 1+65 例通过，pack-entry 第 404 条原始记录后达 180 秒。同一快照单项复跑用 135.23 秒通过 246 对和 6 组保护。p11apiConfigSelection 的 git-pack 原版端达 40 秒，单独复跑整组远端 Git 库场景（各次超时不变）用 56.23 秒通过。p11apiConfigProjection 的 pack-registry #305 与 p11apiConfigTap 的 membership-live #314 原版在回环服务前遇到 ECONNRESET，服务端均未收到请求。前者相邻两次调用间隔 7.212 秒，不能据此确定断线原因。两份快照独立复跑分别用 73.16 秒和 13.08 秒通过 396 对和 319 对，以及各自保护和差异检查。并行负载较高，后续同树导出在私有内存盘目录错峰重跑。
- p11apiExecRunBBBB 中原版 labels #109 的 audit 加 reify 超出外层 397,843 ns。计时原断言保持。深路径打包独立采样中一次完整重跑两组均通过，耗时 39.55 秒与 28.16 秒，前者 Node CPU 采样 5,325 次，包括 minimatch 的 slashSplit 1,894 次和 #matchGlobStarBodySections 1,477 次。未确认先前超时均有相同原因。

- p11apiExecTapBBB、p11maskBBB、p11apiBrokerBBBB 的 labels #45、#1、names #9 和 p11apiConfigEnvBBB 的 audit-fix #280 仍触发原版阶段计时断言，超出外层分别为 230,743、1,551,702、348,046 与 193,858 ns。保持全部检查和控制样例。

- p11apiConfigAgent 在 libnpmexec 的 test/registry.js 第 26 项（npx tree triggers manifest fetch）达 TAP 超时，文件总时长 30.096 秒。保留原时限，同快照独立运行 25 文件用时 27.874 秒通过。
- writerTrace 的 6 路诊断逐轮要求深路径连续 20 次及普通 65 例全过，且 Node 启动 6 秒仍未完成即用 gdb 采集一次调用栈。108 轮中 18 轮通过，90 轮在深路径达 40 秒即失败。共完成 451 次深路径比较、18 次普通组比较，没有在采样栈中看到 AwaitCollectionBackground 或 Platform::Shutdown。该诊断本身有暂停进程和多路争用的开销，不能用其失败率推断默认套件的超时概率。保留默认门禁时限和原用例。

- p11apiConfigTapB 中 libnpmexec 的 test/registry.js 第 20 项触发 TAP 超时，文件共用 30.229 秒，同一快照独立运行该工作区 25 文件通过，registry.js 用时 20.424 秒。p11apiConfigDefinitionB 的原版 repair-errors #59 中 audit 与 reify 计时合计超出外层 1,136,031 ns，保留所有断言。
- 同步通道首轮 arbClientTapA 检出 calls.cjs 对两类端点的选择尚未直接覆盖。追加真实受限端点的成功、拒绝与关闭测试，libnpmexec 25 文件通过，四项覆盖率恢复 100%。Arborist 的通道测试同时检查进程内模拟错误和真实 Worker。进程测量使用 Linux /proc，只向独立测试拥有且核对过完整 argv 的 Lean 进程发信号。

- p11apiConfigCatalogB 的原版独立重叠观察和 p11apiExecRunBBBBB 的 labels 默认引擎 preview 第 1 例中，audit 与 reify 的计时之和分别超出外层 1,297,118 和 76,905 ns。保持全部原始顺序、时长和断言，按同树重跑。
- 尝试异步化 exec 的初始选择时，arbExecEntryA 第一个用例的立即事件顺序变化。保留同步入口后，arbExecEntryB 又在多包查询时观察到读取清单与查询交错次序变化。两次改动均已撤回。改为按同步协议复用进程，arbExecEntryC 的 12 组套件通过，但 arbExecTapC 观察到大量短时模块实例会积累进程退出监听器。现将 exec 的共享通道绑定到仍有调用在进行的库实例，重叠调用结束和异常退出时检查回收。arbExecTapD 的 registry.js 用时 17.247 秒，26 文件通过且未再打印监听器告警。不能单据本轮时长断言原超时已排除。

- `python3 scripts/arb_runtime.py` 仅在忽略的构建目录中部署 hosted-git-info 10.1.1 与 lru-cache 11.5.2，用于提供 JS 调用者可见的 Git 对象、原型和方法。解析、类型选择与别名结构由 Lean 负责。两包固定来自上游基准对象。安装时检查清单、版本、文件类型和树摘要，运行时再验摘要，独立 TAP 运行结束后复核。临时目录包括两个 npm 导出，只有测试依赖和对照端使用原版 npm-package-arg。
- p11apiConfigAuthError 的原版计时重叠观察与 p11apiConfigIntegrated 的原版 labels 检查分别超出外层 268,673 和 146,711 ns。保留原始计时断言和同树重跑。

- p11apiConfigAuthBB 原版 audit fix 中 audit 与 reify 合计超出外层 580,839 ns，保留计时断言。重跑仍从完全相同的 Git 树导出。

- p11apiConfigTapBB 在建立快照时与开发目录的增量构建并发，复制 ApiPackTrust 等缓存文件时出现 13 条找不到路径的诊断，尚未开始运行测试。后续从单独保存的固定构建缓存复制，再在目标源码树运行完整 Lake 构建、测试与差分。
- p11apiArbSelectors、p11apiArbMatch、p11apiArbHash、p11apiArbLoader 的原版 audit 和 reify 耗时合计分别超过外层 2,264,505、1,998,699、1,292,812、1,067,215 ns。与前述原版计时重叠相同，保留完整断言、输出和同树重跑。
- `python3 scripts/check_chars.py` 用隔离的 Node 枚举从 0 到 0x10ffff 的每个码位，按已固定的 npm 匹配器使用的字符类别交集分段。检查 [Lean 数据](../Vnpm/Registry/CharacterData.lean)逐字节相同，包含 Unicode 版本。无网络或系统区域依赖。只有显式指定 `--write` 才重新生成文件。
- p11apiArbApply 的原版 labels 重叠 56,889 ns，保存诊断后同树验证。
- 发布时间过滤第一轮 6,888 组库输入出现 204 处差异。额外 14,976 组中，空花括号选项和从字母序列经过反斜杠产生的空字符串在根斜杠上行为不同，分别固定回归。初次扩大注册表命令样例时，原测试辅助函数只列举了旧模式的可接受目标，对新字符类命中 p 报错。为新模式单列对应目标，原例的目标、错误码、请求数、文件和原始时间检查不变。
- p11apiConfigEnvBBBB 的原版 labels 检查重叠 771,709 ns，仍保留计时检查。

- 13:51（UTC+8）运行 p11apiConfigFieldBBB、p11apiConfigStoreBBB、p11apiConfigCredentialBBB 的组在结束前收到 SIGTERM。跟踪器记录发送者为宿主 Codex 进程，原因未确定，三个快照均按中断处理，原 Git 树完整重跑。各快照的标准输出、原始诊断和独立缓存互相隔离。
- arbValidTapA 的原测通过，适配层 dep-valid.js 有 5 个 JS 分支未覆盖。扩充目录参数、归档属性、未指明 Git 引用和非法版本类型后，arbValidTapC 仍有 1 个未覆盖分支。补测非字符串类型后 arbValidTapD 通过四项 100% 检查。差分 arbValidA 发现真值数字版本和非空版本范围组合时，上游抛 TypeError。按上游对空值、错误范围、任意版本、实际比较的顺序区分，arbValidB 原输入全过。
- p11apiConfigDefinitionBB 的原版 audit/reify 计时重叠 1,761,068 ns。保留原始断言和独立重跑。

### P11.12d.9 注册表联合测试和未替换的 Arborist 类

- 从 registry-resolved 开始，原测直接构造真实的 Node、Edge 等对象供两个已迁移模块读取。只运行该文件时模块断言通过，原版其他类的覆盖不足，arbRegTapA 合计语句覆盖率 57.36%。[驱动](../scripts/api_arb_tap.py)现先在没有适配层的隔离导出目录独立运行完整 60 文件工作区，核验原始计划和四项 100%。要求与 [P11.5](#p11-隔离回归) 相同的 sk 地区数据和回环 fixture。适配层加载原测时只有指定的直接导入改道，原版 Node 仍是测试输入生成器。
- 两轮保留相同的测试字节和快照，第二轮使用 NYC 的 `--no-clean` 复用原始覆盖记录。arbRegTapB 发现 TAP 会按进程名用 ProcessDB.expunge 删除相同测试的旧计数，合计语句覆盖率 98.97%。arbRegTapC 给全部第二轮文件传绝对路径后，镜像的 test/debug.js 两个预期不可达的抛错回调被 TAP 当作产品代码，合计 99.97%。现只有重复运行的原文件使用绝对路径区分两轮 ID，首次运行的镜像与补充测试仍按原 TAP 相对路径启动。
- arbRegTapD 分别检查基线和累计报告，二者四项均为 100%。检查第一轮的每份原始计数文件 SHA-256 保持不变，第二轮逐个核对测试计划、原测字节、适配器和入口路径、实际导入次数。另按第二轮的新增记录逐一断言适配层所有语句、函数和分支计数为正，模块按绝对路径区分。任何原版同名命中都不能替代适配层命中，60 个原版文件单独报告。覆盖率不涵盖未加载的文件，也不表示 Lean 的行为等价性。
- p11apiArbCaseMap 的选择用例 #260 中，原版 reify:save 结束行出现在 bulk POST 响应之后，vnpm 在此之前。保留原始顺序断言与失败记录。同一快照完整重跑 483 组选择、72 组标签与数组、6 个脱敏检查通过。再次单独运行 #260 的 512 对输入均逐项匹配，尚无稳定复现。

### P11.12d.9 补丁与隔离条件

- 上次推送前在无可用网卡的环境中，原版 local-address 的错误文本以 `Must be ` 结尾，vnpm 为 `Must be one of: null`。保留失败。隔离回环下 7,331 组常规与 384 组补充选项比较通过，空接口情况仍需单独处理。
- arbPatchA 的项目名与隔离目录初始化冲突。改用单独的 patch-project。arbPatchB 在第 4,949 例发现读取多个选择器属性的次数有差别，保留可观察的访问顺序后重测。arbPatchTapA 的分支覆盖为 98.03%，补充非文本路径后达 100%。改写选择递归并完成证明后，重新运行 arbPatchD 和 arbPatchTapC，另跑 CLI 的 164 个补丁安装用例。
- p11apiConfigAuthErrorB 在 pack-file 的第 566 行原始记录出现两对额外的 tar 日志，临时目录中 bin.js 等文件打开时报 ENOENT。该场景在同一 Node 进程中先运行原版，拍摄文件树后立即重置共享 HOME。失败发生在默认线程池的拒绝路径，串行池的 32 组比较已通过。在同一快照独立运行整个 pack-file 三次，分别用时 45.07、43.90 和 44.65 秒，每次 339 组直接对照、120 组失败、33 组写入、36 组差异和 8 组保护全部通过。保留原始日志和断言。
- p11apiArbChanges 和 p11apiArbLoaderTap 的 tarWriter 深路径原版归档均触及 40 秒限制，完整门禁未通过。两者均保留原超时和全部数据。

- 在 p11apiArbChanges 和 p11apiArbLoaderTap 对应快照分别独立运行三次 check_writer。六轮各自深目录 1 例和普通 65 例均通过，仍按每子进程 40 秒限制。后续将新门禁启动间隔拉长。
- arbPatchFileTapA 补充用例手计行号 8，diff 生成器的 67 个等号分隔行使实际坏行位于 9。保留不含分隔行的第 8 行断言，另加包含分隔行的第 9 行断言。arbPatchFileC 独立检查两种输入在上游与适配层中的完整错误和未写入状态。arbPatchFileTapB 两轮通过。

### 补丁即时取样的双时序复查

- 旧实现先等待父目录检查，导致只缺一个父目录时，首个创建请求比原版晚一个 JS 回合。单纯绑定 CPU 仍能复现。为两端的整个补丁专项进程设置一个 libuv 工作线程，用临时 FIFO 确定工作顺序。第一轮在同步快照后放行，第二轮在同步快照前等初始请求结束，两轮都让 JS 回调留在下一回合。对照保留原始断言和三份原始文件树。固定顺序不代表所有时刻的观测都相同，尤其多层父目录的中间回合仍有差别的可能。
- patchOrderBefore 的 arb-patch-file-vh32duxl 在第 2,089 组复现原版出现 d，适配端为空。首次对齐单层目录后，patchOrderA 的 arb-patch-file-n13d4q1n 第 3,371 组发现多层目录过早创建。保留该回归输入，分别处理两种顺序后 patchOrderB 与 patchOrderSeries 的 8 次连续复跑全部通过。这里的测试结果只适用于修正后的代码。
- p11apiExecPureB 与 p11apiArbTransformB 一样，完整差分中参考 tar 生成超过 40 秒。同树 writer159A 保持原限时，1 组深目录与 65 组普通输入通过，原全量失败仍单独保留。

### P2 无可用地址的配置类型回归

- 配置定义把 null 放在地址列表头部。在网卡列表为空时只剩一个 null，原版把这个值作为单独的日志参数发出。addrZeroA 确认 CLI 打印 `Must be null`。上次推送时差分失败的 `Must be ` 来自选项探针的原始事件数组拼接，末尾有空格。两者均与仅可选 null 时的 `Must be one of: null` 不同。addrZeroB 另检出 `config set local-address=null` 验证前未做 nopt 的类型转换。
- [选项探针](../scripts/check_options.py)在原有逐项比较之外增加原始事件参数。addrOptB 中旧的 argvProbe 缺少新增字段，按默认差分入口显式执行 `lake build argvProbe` 后，addrOptC、addrOptD 和 addrZeroE 在空接口和独立回环中通过。在默认差分里再用独立网络命名空间验证空接口，启动原版前核对该域确为 `[null]`，保持原环境不变。此用例需要 Linux 的非特权 user 和 net 命名空间支持。addrWriteA 的扩大样本另外发现 before=0 和 before=1 写入会多报警告，单独处理。

- arbOptA 在 6,754 组比较后发现缺少 edgesIn 时原版错误指向 node，适配层指向 parent。保留完整 TypeError 断言，统一迭代器参数名后 arbOptB 的 6,757 组比较和 4 组协议拒绝通过，重新运行 arbOptTapB 的两轮覆盖均通过。

- p11apiArbSelectorsB 的原版 audit-fix 第 162 组（registry-162/js/stderr）中，audit 和 reify 计时合计超过外层 65,401 ns。原始观测和严格断言均保留，仍需从同一 Git 树复验。

- p11apiArbDiscovery 的 check_writer 中原版 Node 归档超过每进程 40 秒限制。同一快照独立三轮，每轮深目录 1 例和普通 65 例通过，共 198 个输入。保留首次超时和原限制，独立通过不等同于整套通过。
- yarnDirectA 首次把两端 YarnLockEntry 对象直接存入事件数组，deepStrictEqual 要求两个独立模块的构造器原型是同一个引用。yarnDirectB 先逐个断言各端条目原型严格等于本端公开 Entry.prototype，再用与返回值相同的结构观测记录类名、属性、描述符、别名索引和序列化结果。5,645 组完整对照及 8 组输入拒绝通过。

- 按批次运行时，宿主会话 52801 收到父进程发送的 SIGTERM，记录为退出 143。p11apiConfigFieldBBBB、p11apiConfigStoreBBBB、p11apiConfigEnvBBBBB、p11apiConfigCredentialBBBB、p11apiConfigAuthBBB、p11apiConfigIntegratedB、p11apiConfigTapBBB、p11apiArbMatchB 未完成。已核对进程结束，留存对应脚本、日志与原始观测，对未完成树按较小批次重新运行全部检查。

- p11apiArbExtensionTap 和 p11apiArbTransform 在相同的原版深目录 tarWriter 测试中超过进程时限。对两个冻结目录分别运行三轮完整的 check_writer，每轮各 1 个深目录和 65 个常规归档输入均通过。保留原 40 秒限时和两次首次超时记录，整套结果按后续原树复验单列。
- lockMetaTapA 的 51 份断言通过，但适配层漏测无包名的规格分支。加入裸范围 ^2.0.0，经 lockMetaTapB 再运行，原断言和独立的语句、分支、函数、行检查通过。

- legacyLockTapA 的补充测试漏掉同时含字段 integrity 与 resolved 时沿用原版地址的分支。legacyLockTapB 单独验证后，legacyLockTapC 同时保留有、无 integrity 的两种输入，逐项核对地址和 inBundle，49 个适配文件覆盖通过。

- p11apiExecPure 上游独立计时观察 clock-w05ds0qx/1-4，原版 audit 137,669,742 ns 加 reify 103,699,876 ns 比 summary 238,986,347 ns 多 2,383,271 ns。保留原始时钟数据和原断言，安排同一快照重跑完整套件。
- lockDocA 在第 960 组对象比较发现，双方都删除同一个字段时，原版回退会把值为 undefined 的键写入结果，单看 JSON 序列化无法观察。保留描述符断言，改为由 Lean 生成有序变更后，lockDocB 和继续加入中间层类型变化的 lockDocC 通过。共享解析错误类另过 libnpmversion 的 12 份 TAP。

- lockLoadA 第 814 组加载未完成 Yarn 条目时，两个独立模块的私有 Symbol('null') 不可能共享引用。lockLoadB 在各自模块先验证与新实例哨兵严格相等、未注册为全局符号，跨模块比较类型、描述、字符串和属性描述符。3,502 组对照和 7 组拒绝通过，全部 550 个锁文件样例前后快照一致。外层调试 shell 首次出现 /etc/bashrc 的 BASHRCSOURCED 提示，去除继承的 SSH 会话环境再次通过，两个 Node 子进程检查均要求空 stderr。

- p11apiArbIdentity 的适配层 config/test/index.js 在第 37 个子测 min-release-age=0 does not set a before filter 收到 TAP 的 SIGTERM。文件用时 30,095.047 ms，限时 30,000 ms。同树运行 python3 scripts/api_tap.py config，17 份全部通过，文件用时 22,912.681 ms。未放宽限时，等待该快照完整套件复验。

- p11apiArbPatches 在适配层 config/test/index.js 的第 42 个子测期间超过 30,000 ms，文件用时 30,223.027 ms，保留超时及完整日志。原快照运行 python3 scripts/api_tap.py config，17 份均通过，test/index.js 用时 24,765.319 ms。没有改动限时和断言，整套仍需同树复验。

- nodeExplainTapA 新增的同步 TAP 用例 11 条断言均通过，但我遗漏了 t.end()，因此该文件仍失败。补上结束调用，nodeExplainTapB 保留全部原断言，累计 68 份 TAP 和适配层覆盖检查通过。
- p11apiConfigTapBBBB 的选择测试 selection-6bokmvy1/registry-123 中，上游原版先输出本地服务的响应和元数据缓存未命中，再输出 reify:save 计时。vnpm 的 reify:save 先于这两行。完整保留 stderr 和顺序断言，同一快照再次运行 check_arborist_picker.check_picker。

- p11apiConfigTapBBBB 的原树复跑 picker142B 完成 483 组选择、72 组数组与标签及 6 组输出检查。首次的 reify:save 并行次序差异仍记录在上。
- p11apiArbSelectorsBB 的原版 labels-7z72gz_o/preview/default-engine/registry-2 计时中 audit 88,193,615 ns 加 reify 23,524,722 ns 比 bin:audit:script 110,436,504 ns 多出 1,281,833 ns。原树复跑 labels144A，通过 144 直接、48 并发、48 预览保存、6 默认运行时和 18 组拒绝，保留原有断言。
- 为处理配置文件测试的 30 秒时限，cfgChanTapA 先复用 15 个纯调用。index.js 缩短至 5,665.02 ms，但 definitions.js 重载模块后各自启动线程，出现监听器数量警告，文件用时 31,012.516 ms 触发超时。改为同一路径和 JS 环境复用一条 20 个入口的会话。cfgChanTapB 和后续两轮完整配置 TAP 均通过 19 份，未再观察到该监听器警告。index.js 分别为 5,932.187、6,671.11、6,526.186 ms，definitions.js 分别为 6,752.469、8,323.844、7,811.964 ms。
- cfgChanTapC 的随后一轮 libnpmexec 在 test/registry.js 第 26 项达到 30,298.459 ms，覆盖率已满，套件仍按失败处理。cfgChanExecD 复跑整套 26 份通过，同一文件 27,867.163 ms。所有测量保留原 30 秒限时。

- nodeBinsA 的 4,680 组路径对照通过后，在 nodeBinsB 增加手册项的 getter。第 4,686 组原版遇到无效首项立即结束，适配层多读了第二项。改成每次只提交一个手册项，并保留路径类型异常。nodeBinsC 的 4,689 组直接比较和 7 组拒绝及 nodeBinsTapB 全部通过。

- p11apiArbMatchBB 的上游 audit-fix-anztjf1q/default-engine/registry-0 计时中 audit 219,360,429 ns 加 reify 76,746,854 ns 比 bin:audit:script 292,585,102 ns 多 3,522,181 ns。保持原断言，原快照 fix145A 复跑通过 334 个主用例、7 个默认运行时、21 个受限选项与 12 个编辑竞态用例。

- p11apiArbExtensionTapB 的上游计时中 audit 102,352,581 ns 加 reify 28,964,344 ns 比 bin:audit:script 131,106,256 ns 多 210,669 ns。保留断言，在同一快照 labels147A 复跑通过 142 个直接和 50 个并发标签用例、48 个预览保存、6 个默认运行时和 18 个拒绝用例，整套仍待重跑。

- nodeDepsTapA 在上游基线运行期间收到 SIGTERM，退出 143。nodeDepsTapB 从头执行相同入口，原测和补充测试连同覆盖率检查通过。

- nodeRelTapA 的 arb-node-relations.cjs 分支覆盖为 94.11%，缺少右操作数非字符串分支。新增数字版本及原始错误消息断言后，nodeRelTapB 通过完整入口及四项覆盖率。

- nodeDataA 在第 9,282 组对照发现路径为 `/` 的节点在根挂接前后有不同的 linksIn。加入真实根设置的首个状态转换并增加目标槽断言，nodeDataB 通过 11,780 组原版对照和 5 组拒绝，nodeDataTapB 覆盖有路径和无路径保留两种分支。

- nodeRootTapA 的 arb-node-root.cjs 未走完链接祖先的非调试路径、无原 fsParent 的顶层收养、无普通父节点的链接配对和已有同根依赖。加入真实节点与索引上的回归断言后 nodeRootTapB 保持 27 份原测和 48 份补充全部通过，四项覆盖率均为 100%。

- linkTapA 的全部文件和覆盖率通过，但镜像中的 tree-check.js 直接读取 Node 已缓存的 Edge，首次装载钩子只计到 64/65 次导入。增加对直接缓存命中的路径和导出对象同一性检查，保留 65 次导入要求。linkTapB 通过 29 份原测、49 份补充测试和 65 次导入，适配层四项覆盖率均为 100%。

- p2ConfigZero 的 arb-patch-file-q84_e848 第 692 组新文件写入，在返回 Promise 后、等待其完成前的原版取样中已有目录 d，适配端当时仍为空。最终文件 d/当前 文件.txt 的字节、模式与链接数一致。原版先发出异步 mkdir，有中间状态取样竞态。保留三次快照和断言，原快照 patchFile170A 复跑 1,684 组直接、9 组拒绝及 6 组差异通过，完整回归仍需重跑。

- queryPlanTapA 新增测试第 24 项预设 extraneous 节点不带 optional 标志。隔离运行 queryPlanOptionalA 证实原版 calc-dep-flags 保留该节点的默认 optional，显式关掉后为空，再开启后恢复唯一匹配。queryPlanTapB 同时断言初始、关闭和恢复三种状态，保留空结果断言，补充存储链接及两级入边覆盖。完整套件通过。

- p2ConfigWriteDate 的 arb-patch-file-m0wj8l6d 第 440 组再次在等待 Promise 完成前观察到原版先建立父目录。同树 patchFile171A 的 1,684 组原版对照、9 组拒绝和 6 组独立差异均通过。保留全部取样，和 p2ConfigZero 一起排入完整回归。
- queryMatchTapA 的属性数组用例缺少首项为假值的分支。queryMatchNullProbe 在原版核对缺失属性和数组首项为 null 对空字符串的不同结果，分别增加根和全树断言。queryMatchTapB 四项覆盖率均为 100%。

- p11apiArbNesting 的 arb-patch-file-rdrtp25r 第 620 组在等待 Promise 完成前也观察到原版先创建目录 d。同树 patchFile172A 的 1,684 组直接比较、9 组保护和 6 组差异通过，继续保留三次快照并完整复验。

- queryNoticesTapA 把 `:root:not(:root)` 当作无候选集合，实际嵌套的根是选择器本身，外层还保留项目根。queryNoticesB 对原版和适配端同时断言其读取一次、数据为 `{}`，并确认 `:not(*)` 排除全部节点、读取次数为零。补充套件将两组断言分开，保留原有数据内容和读取计数检查。全部数据来自内存。

- nodeMirrorTapA 在字节一致的 Node 原测中通过全部断言和原始快照。同步复制的 `test/fixtures/utils.js` 被 NYC 纳入适配区统计，其第 6、14、18 行和 `printTree` 未全部走到，四项门槛失败。增加对原 fixture 的 Set、字符串、Map 和树输出断言，并将其加入必检文件。

- nodeMirrorTapB 的新增样例把 Map 键当作路径。固定原版的 `normalizePaths` 对 Map 保留名字，只转换值。保留与原版的直接对照，分别断言未处理的键和显式调用 `normalizePath` 后的键，同时检查所有嵌套值。原版测试、fixture 和快照未改动。

- trackerA 第 4,168 项发现非字符串键触发的 TypeError 含局部变量名，原版为 `key.match`。保留异常对象、完整消息和事件对照，以相同的键访问重现宿主错误。trackerB 通过全部 4,650 组操作序列与 8 组协议拒绝。

- p11apiArbOptional 的原版 audit-fix-fcz_ye04/registry-320/js 中，audit 12,776,055 ns 与 reify 10,052,757 ns 之和比外层 22,388,671 ns 多 440,141 ns。同一快照 fix174A 保留所有断言，334 个主用例、7 个默认运行时、21 个选项和 12 个编辑竞态用例复跑通过，完整套件排队重跑。

- p11apiArbPeerSets 的 audit-fix-jy8y6bsb/default-engine/registry-6/js 计时 74,470,836 ns 加 33,306,434 ns 比 107,645,181 ns 多 132,089 ns。同一快照 fix175A 保留原断言复跑 334 个主用例、7 个默认运行时、21 个选项和 12 个编辑竞态用例通过，另排完整复验。

- diffScopeA 的第 9 组输入含空筛选节点。原版对 `filterNode` 解构，适配端改用相同解构，保留原生 TypeError 消息。diffScopeB 的 10,240 组和全部 5 组协议拒绝通过。

- p2ConfigWriteDateB 的 arb-patch-file-io2x9gtf 第 548 组复现父目录中间状态差异。同树 patchFile171B（第 872 组）和限制 CPU 0 的 patchFile171C（第 440 组）均有同类差异，目录分别为 words 和 d，完成后内容一致。patchFile171D 常规独立复跑 1,684 组、9 组拒绝和 6 组差异通过。全量重试和消除时序差异仍未完成，保留即时取样，不把单项通过当作完整通过。

- p11apiArbTransformB 在原版 `pacote.tarball` 深目录场景超过 `check_values` 的 40 秒，同树 writer151A 沿用原超时，1 组深目录和 65 组常规 tar 对照通过。p11apiArbOptionalB 的 arb-patch-file-u7sia_0k 第 836 组，原版即时取样看到 words，适配端尚未创建，完成后的内容与模式相同。同树 patchFile174B 全部 1,684 组、9 组拒绝和 6 组差异通过。两份全量结果仍记为失败。

- p11apiArbOverrides 的 arb-patch-file-bm9nw5o0 第 944 组同样只在即时取样发现 words 目录。同树 patchFile177A 专项通过，仍需全量重试。

- 修正前的 p11apiArbLockDocument 全量 arb-patch-file-snzuppgb 第 1,016 组与同树 patchFile185A 的 arb-patch-file-rb6n7xgo 第 728 组均在立即返回时看见原版创建的父目录（words 与 d），完成时内容一致。旧树两次失败均保留，另见双时序复查。

- p11apiArbHiddenLock 的 exec-lock-cpfthbd7 第 26 组中，正常结束子进程后，退出事件与下个等待者进入的顺序在两端相反。同树 execLock186A 的 28 组直接比较、82 组保护和 6 组差异通过。保留完整事件顺序断言和原全量失败。

- 修正前 p11apiArbLockEdge 全量中的 arb-patch-file-z3wsgovo 第 440 组即时取样只在原版看见 d，完成时一致。同树 patchFile188A 的 1,684 组直接比较、9 组拒绝和 6 组差异通过，原全量仍为失败。
- cacheA 第 1,944 组的 LRU 状态含缓存本身。两套加载路径下的类和闭包引用不同。cacheB 逐次要求状态的 cache、value 与各自实例及原始输入同一，再比较全部状态、缓存自有属性描述符、闭包名与参数数目、对象顺序和日志。3,992 组、11 组协议拒绝通过。
- p11apiArbLockFormat 全量的 exec-lock-_2c7d0x2 第 26 组中，原版先记录子进程退出，候选先记录下一次进入。保留原顺序、退出码与信号断言。同树 execLock189A 的 28 组直接比较、82 组保护和 6 组差异通过。
- 修正前 p11apiArbYarn 全量的 arb-patch-file-hd54b53z 第 476 组立即取样仅原版看见父目录 d，最终状态一致。同树 patchFile182A 的 1,684 组直接比较、9 组拒绝与 6 组差异通过。均保留最初全量失败。
- 修正前 p11apiArbLegacyWrite 全量的 arb-patch-file-gau1wqwy 第 404 组即时取样仅原版看见父目录 d，完成时一致。同树 patchFile190A 在 arb-patch-file-1l8vzefl 第 512 组又出现相同的取样差异。保留两次失败。

### Arborist 入口和基线回归

- p11apiArbLockCommit 的配置测试 definitions/definitions.js 在 30 秒限制失败。同树 config191A 中 index.js 也在原时限失败。p11apiArbLockMeta 和同树 config183A 的 index.js 均超时。保留原超时和每项覆盖率检查，见 P11.12d.8e.4 的配置会话优化。
- 修正前 p11apiArbLegacyLock 的 arb-patch-file-1llmxyst 第 584 组即时取样仅原版看见父目录 d，最终内容一致。同树 patchFile184A 的 1,684 组直接比较、9 组拒绝和 6 组差异通过。
- constructorTapA 新登记两个类入口后，旧测试的四处原版树装载也被改向新类。入口当时没有装载方法，差分、查询、Yarn 和 Shrinkwrap 原测失败。constructorTapB 保留这四处准备树的原版调用，单独查验测试路径与真实导出对象，不计入适配导入数。所有原适配调用及新增入口的六次直接导入均另行核对。迁移装载器后须再对照完整的树和调用。
- ctorA 的 JSONL 写入器无法直接记录 BigInt。ctorB 保留类型和十进制文本，并验证工作区对象与值的同一性，定位到 null 构造参数的属性读取报错差异。为 follow 恢复默认值后，ctorC 全部对照通过。

- p11apiExecPureBB 的完整差分在计时检查失败。原版两个事件的耗时之和比 bin:audit:script 多 1,819,976 ns。同树 fix159BB 的 76 并发、228 直接、20 禁用、10 离线与 7、21、12 组附加情形通过。保留原时序断言和失败。
- p2ConfigWriteDateBB 及同树 config171BB 的配置测试 test/index.js 仍超过 30 秒，分别为 30,126.525 和 30,120.559 ms。两次结果均保留。配置通道复用前的快照须按原限时重新验证。
- p11apiArbDependencies 在 exec-lock-3_5b5y5j 第 27 组，收到 SIGTERM 的子进程退出事件和等待者进入的顺序相反。旧树 execLock193A 的 28 组直接比较、82 组保护与 6 组差异通过，未覆盖原失败记录。调整尚未提交步骤的顺序后，配置会话、补丁时序和锁退避的修正先参加后续全量回归。逐步比较改动的文件、增删行和最终树对象，未改写历史。
- 调整前 p11apiArbNodeFlags 全量 libnpmexec/test/registry.js 于 30,083.564 ms 超时，保留 30 秒限制与原始记录。同树 exec194A 的 26 个测试文件、98 次导入和 30 份摘要通过，四项覆盖率 100%。

### 虚拟树与旧快照复验

- `test/arborist/load-virtual.js` 使用原临时导出中的测试、fixtures 和快照，按解析后路径核对三个直接导入、原始快照读取和全部摘要，禁止该文件加载原版 Arborist 实现。virtualTapA 原测和适配区覆盖通过。virtualTapB 增加上述快照读取与加载路径检查，通过。diff、query-selector-all、yarn-lock、shrinkwrap 的四个树准备入口继续分别计数。
- 调整前 p11apiArbNodeInfo 的配置测试 test/index.js 及 config195A 同树复验分别用时 30,052.985、30,078.838 ms，均达到 30 秒限制。保留两次输出。
- 调整前 p11apiArbNodeBundle 在 arb-patch-file-mxyhqe_0 第 440 组即时取样仅原版看见目录 d，完成后相同。旧树 patchFile196A 的 1,684 直接、9 拒绝及 6 差异通过。
- 调整前 p11apiArbLockSave 在 reify inside audit 的计时关系失败。同树 fix192A 的 78 并发、226 直接、20 禁用、10 离线及 7、21、12 组附加情形通过。以上旧快照的局部复验均不算作新顺序下的完整差分。

- 修正前 p11apiArbNodeExplain 的 arb-patch-file-mah6yca_ 第 620 组与同树 patchFile197A 的 arb-patch-file-uxicj0t6 第 728 组都在即时观察中仅原版看见目录 d。两份原始结果均保留。
- actualPathsA 第 830 组用目录名 `..\name` 触发上游的相对路径终止条件。原版搜索路径为空，vnpm 多返回两个目录。修正 CLI 和 API 共用的边界谓词后 actualPathsB 的 8,389 组通过。新增 CLI 单测还覆盖普通双点前缀及仅共享文件系统根目录的分支。

### 实际树装载与回归

- actualTapA 在直接加载的 `test/arborist/load-actual.js` 中记录 4 次导入，包括 libtap 的 MockedModule 对 Arborist 的加载。单独断言 `tree-check.js` 模拟键解析到 vnpm，若模拟环境中又加载真实模块则失败。保留 `test/arborist/load-virtual.js` 的原导入和原快照检查。
- actualB 新增的根链接成功用例误写 `../library`，导致两个实现都报告 ENOENT。将目标改为夹具根目录下实际存在的同级 `library`，保留成功断言与独立的 `../missing` 拒绝用例，actualC 和 actualDirect 完整通过。
- p11apiExecPureBBB 计时断言失败。labels-m9eosi_6/names/registry-12/js 原版两个阶段 67,269,185 + 25,943,941 ns 比脚本总耗时 92,240,929 ns 多 972,197 ns。同树 labels159BBB 的 144 直接、48 并发、48 次预览、6 次默认引擎与 18 个替换拒绝通过。仍需完整回归。
- 调整前 p11apiExecOptions 的 arb-patch-file-lkeyilts 第 404 组再次即时观察到父目录差异，patchFile199A 的 1,684 直接、9 拒绝及 6 差异通过。

### 安装条件与回归

- p11apiArbOverridesB、p11apiArbLockMetaEarly 和调整前的 p11apiArbNodeBins 中，libnpmexec/test/registry.js 先后用时 30,144.421、30,086.706、30,078.579 ms，均触发原 30 秒限制。同树依次复验 exec177B、exec186EarlyA、exec200A，26 个文件、98 次导入和 30 份摘要分别通过，四项覆盖率 100%，用时 18,487.989、18,599.637、17,904.981 ms。3 次完整回归失败均保留。
- 调整前 p11apiArbNodeOverrides 的 arb-patch-file-ckp35osr 第 836 组即时取样仅原版观察到目录 words。旧树 patchFile201A 的 1,684 直接、9 拒绝和 6 差异通过。
- installChecksA 第 22 组数字版本与合法范围相遇时，原版抛出 TypeError。调整非字符串版本的读取和错误分支，installChecksB 的 8,522 组通过。扩充后 installChecksC 第 8,522 组暴露混合排除列表对以 ! 开头实际值的误匹配。修正共享规则，installChecksD 和 installChecksDirect 均通过 8,627 组和 10 组拒绝。CLI 的 installChecksCliA 通过 628 组平台、5,622 组选包、724 组顺序以及 Arborist 选包对照。
- p11apiArbPatchOrderEarly 在 labels-e3dkiyl3/preview/registry-4/js 的原版两段计时 30,532,047 + 13,709,338 ns 超过脚本总耗时 44,237,898 ns。同树 labels183EarlyA 的 144 直接、48 并发、48 预览、6 默认 VM 和 18 拒绝复验通过。保留首次失败及原断言。

- 调整前 p11apiConfigChannel 的 repair-errors-j99_wpo5/registry-126/js 在原版计时断言失败，73,163,366 + 67,627,578 ns 超过 140,644,601 ns。同树 repairErrors198A 通过 80 帧、16 摘要、98 并发、30 直接、24 次即时及 24 次常规比较，保留 27 次预期脚本失败和首次完整回归失败记录。

- p11apiArbLockEdgeEarly 中 pack-entry-7p0621j5 第 195 组原版读取本地注册表时出现 ECONNRESET，本次在本地服务没有留下请求，响应计划仍有两项。上一笔原版 HTTP 案例结束距本次调用开始 5,997 ms。同树 packEntry191A 复验 246 对（含 37 失败、33 写出）和 6 保护均通过。另在独立回环环境中使用相同 archive-http.cjs 夹具和 Node v24.21.0，对 3 个仅发一条 GET 的连接观察到 Keep-Alive 声明 5 秒，默认服务超时和缓冲 5,000 + 1,000 ms，读取响应后约 6,004.62、6,004.48、6,004.29 ms 收到连接终止。与空闲关闭竞争相符，未证明单次失败的唯一成因，保留原配置、超时、断言与失败。

### 理想树标记与旧快照复验

- p11apiArbLockDocumentEarly 的 labels-05ngj9xt/registry-87/js 原版两段计时 53,025,841 + 17,514,360 ns 超过 69,633,889 ns。labels188EarlyA 的 labels-5f9244ep/names/registry-9/js 复现 64,209,827 + 45,905,112 ns 超过 109,683,044 ns。labels188EarlyB 固定 CPU 44–51 降低并发，139 直接、53 并发、48 预览、6 默认 VM 与 18 拒绝均通过。两次失败和原断言保留。
- p11apiArbOverridesBB 的旧补丁实现 arb-patch-file-uwowzenx 第 656 组、同树 patchFile177BB 的 arb-patch-file-9ry5mh14 第 764 组、patchFile177BC 的 arb-patch-file-ukqeaye1 第 512 组均在同步返回时只有原版观察到已创建的父目录，分别是 d、words、d。调整尚未提交的顺序，把已复验的双时序补丁改动提前到覆盖规则之前。每步变更文件和逐行增删内容保持一致，调整后的第七棵树与先前相同，逐一验证受影响的中间树。原版计时失败、已过的旧树按原树单列。
- idealFlagsA 旧节点 setter 给无 add 方法的元数据报 value.add，原版报 meta.add。修正 setter 后以 4 组异常输入单独断言消息和失败后保持相同元数据对象。标记主测试使用真正的 Shrinkwrap，另验节点构造 11,780 对、5 拒绝。

### 理想树问题边与既有快照复验

- p11apiArbActual 在 labels-4105vo3z/registry-53/js 的原版输出中，两段计时 41,435,382 + 15,587,329 ns 超过脚本计时 55,913,855 ns。保留原断言和原始记录。同树 labels241A 固定 CPU 44–51 复验 143 组直接、49 组并发、48 组预览保存、6 组默认 VM、18 组拒绝通过。局部复验不计入完整差分。

- idealUpdatesA 第 271 组的前置全局 loadActual 在两次独立运行中以 p,a,b 和 p,b,a 的顺序形成 dependencies。idealUpdatesB 在进入 userRequests 时先断言全局更新的输入为空，再以相同顺序加入 b、keep 并指定待更新名称，隔离前序并发 stat 的影响。仍按原顺序比较完整对象、显式边和日志。原版完整构树中的并发顺序未据此判定。

### 拒绝流的异步收尾

- p11apiArbNodeInfoEarly 的 pack-file-fqbk_op9 第 571 行在原版返回时记录到 tmp/XKQ9QC 的 bin.js 和 data。重置目录后第 572 行的候选日志中出现同一随机目录打开 package.json 的两条 ENOENT，原始日志已保留。同树 packFile198A 的 339 对直接比较、120 组失败、33 组写入、36 组对照、8 组保护检查通过。
- 增加返回后等待 Node 的 beforeExit 事件，在同一目录补拍文件树并单独保留这段时间的全部日志，要求为空。packDrainedA 通过。packDrainedB 在重建可执行文件期间启动 vnpm-api 得到 ENOENT，见 pack-file-guvjcix0 第 736 行。重建结束后 packDrainedC 连续三次完整文件套件通过。每次保留 file.jsonl 的 758 条调用记录，另有 pool.jsonl 的 128 条空闲检查，未修改原版调用或计时归一化。

### 隐藏锁循环目录与计时复验

- p11apiArbLockSaveEarly 的 arb-hidden-lock-j8cs2wfe 在已完成 166 对后，给循环目录设置时间戳报 ELOOP。同树 hidden195A 的 168 对与 6 组拒绝通过。隐藏锁测试改用已有的逐层物理父目录检查，保留每个逻辑别名，明确断言指向 missing 的断链和超过 40 层的链接。时间与快照使用相同物理入口，函数返回后再核对全部别名和对应路径。
- hiddenStableA 和 hiddenStableB 共九次通过。hiddenStress 独立构造相同目录图，2,048 次按展开公式检查每轮 248 条完整路径，并逐项 lstat 和设置非链接项的时间戳。原锁文件和调用参数未变。
- p11apiArbPatchOrderEarlyB 的 labels-3j4n8dde/preview/default-engine/registry-2/js 在参考 npm 中计时 66,445,352 + 21,709,829 ns 超出 88,103,487 ns 共 51,694 ns。原版在 audit 结束前已经调用 reify。保留原断言和日志，labels183A 以 CPU 48–55 复验通过 144 组直接、48 组并发、48 组预览保存、6 组默认 VM、18 组拒绝。尚需完整复验。

- p11apiArbPatchOrderEarlyWithSchedule 的 @npmcli/config/test/index.js 在 setEnvs 用例处达到 30,066.405 ms 的原超时限制。该快照尚未引入配置通道复用。原限制不变，同树 config177ScheduleA 允许 CPU 0–23、36–95 调度，通过 17 个文件、195 次导入、22 份摘要及四项全覆盖检查，仍需完整复验。

### 并发队列与旧快照计时

- p11apiArbLockFormatEarly 的 labels-lwsidj95/registry-33/js 计时为 62,913,158 + 20,814,540 ns，脚本为 82,325,889 ns。同树 labels192A 的 labels-mxdtsyln/preview/registry-46/js 记录 93,185,045 + 66,416,021 ns，脚本为 157,954,004 ns。上游在结束外层计时前已调用 reify。保留原计时关系，labels192B 使用 CPU 0–23、60–95，通过 140 组直接、52 组并发、48 组预览保存、6 组默认 VM、18 组拒绝，仍需完整复验。
- tapTasksA 的 6 个合成异步函数中部分在首次等待之前就把活动计数减一，记录的函数体峰值为 4。改为等待一个微任务后再扣减，观察未完成 Promise 的槽位峰值，保留等于 6 的断言。tapTasksB 全部通过，直接对照还覆盖即时完成、乱序、同批完成与拒绝后的任务顺序。

### 计时重叠与候选节点覆盖

- p11apiArbLockCommitEarly 的 labels-uokcojp2/registry-135/js 在参考 npm 中计时 62,330,385 + 20,711,644 ns，脚本为 81,287,772 ns。同树 labels194A 以 CPU 0–23、60–95 复验通过 139 组直接、53 组并发、48 组预览保存、6 组默认 VM 和 18 组拒绝。
- p11apiArbNodeFlagsEarly 的 audit-fix-fqtqgwl0/registry-313/js 在参考 npm 中计时 4,368,835 + 9,315,738 ns，脚本为 13,584,326 ns。同树 fix197A 复验通过 226 组直接、78 组并发、20 组关闭、10 组离线、7 组默认 VM、21 组受限开关及 12 组并发编辑。两处原版均可能出现 `workspaces/arborist/lib/arborist/index.js` 先启动 reify 再结束 audit 的重叠，已保留原日志和全部计时断言，仍需完整复验。
- tapCandidateA 断言通过，候选节点语句覆盖率 98.73%、函数 96%。加入项目外目录在 installLinks 开关两种状态下的断言，tapCandidateB 全部通过，适配层 139 个文件、12,904 个计数项四项全覆盖。

### 放置队列之前的旧快照限时

- p11apiArbEdgeWithSchedule 的配置测试 test/index.js 完成 37 个子测试后耗时 30,061.436 ms。同树 config179ScheduleA 的 test/index.js 耗时 30,072.605 ms，test/definitions/definitions.js 在 29,679.139 ms 收到 SIGTERM。config179ScheduleB 两文件耗时 30,394.865、31,003.356 ms，后者第 35 个子测试超时，整套覆盖率未达标。原输出、30 秒限时和覆盖率要求全部保留。
- p11apiArbNodeExplainEarly 的 libnpmexec/test/registry.js 在第 22 个子测试超时，耗时 30,101.921 ms。原覆盖率检查也失败。该项和前项在同一批机器负载下出现，未据此断定根因。
- 允许 CPU 0–23、48–83 调度，按原参数依次复验。exec200EarlyA 通过 26 份、98 次导入、30 份摘要，config179ScheduleC 通过 17 份、195 次导入、22 份摘要，两者四项覆盖率均为 100%。仍需各自完整复验。

- idealPlacementA 初次给候选侧直接构造新根，根的初始标记及锁文件根条目的键顺序与参考侧已有树不同。改为两端各自执行建树前的读取、扩展和请求步骤，在根处理开始事件同时设置依赖，按原字段和顺序比较图与锁。idealPlacementB 全部 512 对与 7 组拒绝通过。
- tapIdealPlacementA 用只有 checkYarnLock 的对象构造夹具，设置 meta 时缺少 add 方法。改为真实 Shrinkwrap 并调用 reset，tapIdealPlacementB 通过，适配层 142 个文件、13,265 个计数项四项全覆盖。

### 递归建树期间的旧快照复验

- p11apiArbTreeCheckWithSchedule 的配置测试 test/index.js 在重复参数累积用例达到 30,064.084 ms，原限时 30 秒。同树 config181ScheduleA 的命令行最小发布年龄优先级用例处耗时 30,128.084 ms；config181ScheduleB 允许 CPU 0–47、60–95 调度，17 份、195 次导入、22 份摘要和四项覆盖率检查通过。
- p11apiArbPrintableWithSchedule 的 labels-coaxnuzz/preview/default-engine/registry-0/js 在参考 npm 中的 audit 和 reify 合计 50,921,201 + 18,434,305 ns，脚本为 69,044,941 ns，超出 310,565 ns。同树 labels180ScheduleA 以 CPU 24–31 复验 136 组直接、56 组并发、48 组预览保存、6 组默认 VM、18 组拒绝通过。
- p11apiArbPatchOrderEarlyWithScheduleB 的 exec-lock-9ciyjv8k 在第 28 组观察到子进程 SIGTERM 与下一次持锁的顺序不同，参考先记录退出，候选先进入。同树 execLock177ScheduleA 通过 28 组直接、82 组保护和 6 组差异。此树尚未引入后面的锁等待计时修正。以上失败原始输出与原断言均保留，三份快照仍需完整复验。

### 打包入口按组选项观察空闲连接

- p11apiArbLockDocumentEarlyB 的 pack-entry-pyu39zqy 在 direct=195、原版读取 @s/demo 时收到 ECONNRESET，回环服务没有请求，仍有两份计划响应。上一条原版 HTTP 调用结束距本次开始 5,998 ms；先前 pack-entry-7p0621j5 的间隔为 5,997 ms。同树 packEntry188EarlyA 完整复验 246 对（含 37 失败、33 写出）及 6 组拒绝通过，仍须完整差分。
- 夹具按组选项记录连接与请求，在下一组 HTTP 调用前等待上一组所有连接自然关闭，保留每组内部的连续请求，未改服务超时、客户端重试次数、180 秒总限时、原始行与原断言。新增 entry-connections.jsonl，逐组检查关闭、错误、方法和请求路径计数。packWindowsA 首次给新断言计算数量时漏计一个注册表对象形式。逐项核对已有六个注册表形式和四个直接地址形式，每种两端各两次请求，前六组每组 40 次，最后一组只有注册表形式共 24 次。
- packWindowsB 连续两轮均通过 246 对与 6 组拒绝。每轮 498 行原始数据、264 次 GET、14 条连接，末次请求到关闭间隔分别为 6,000–6,010 ms、6,000–6,016 ms。另核对前组最后一次关闭不晚于后组首次建立。未把原始失败改为成功。

### Arborist 公开建树入口和计时复验

- [公开建树差分](../scripts/js/arb-ideal-entry.cjs)首轮在第 42 对看到两个真实包的读取先后不同。两份图中的 children、inventory 和边序号相应不同。单 libuv 工作线程的 239 对对照通过；保留每对字段和引用顺序，正式套件在普通线程池中为会读取这两个包的 47 组输入各做两次。让两个读取实际发出，只暂缓指定后到者的 Promise 交付到先到者交付后的下一轮，检查实际文件名和次序。加测从进程当前目录添加本地包的成功和失败。首批 TAP 暴露开发包缺 main 和夹具误以为相对路径以 Arborist.path 为基准，补 main 并分别验证 cwd 相同与不同时的行为。
- p11apiArbIdealReport 的完整差分在原版计时关系处失败，registry-177 的 audit 与 reify 耗时之和比外层多 1,255,664 ns；同树 fix256A 的 registry-24 多 459,958 ns，fix256B 的 default-engine/registry-2 多 166,827 ns。fix256C 复跑保留全部计时断言，82 并行、222 直接、20 禁用、10 离线及附加 7、21、12 组均通过。
- p11apiArbNodeOverridesEarly 的原版 default-engine/registry-2 同一比较多 302,296 ns，同树 fix203A 的 registry-22 多 12,271 ns。fix203B 的 85 并行、219 直接、20 禁用、10 离线和 7、21、12 组附加检查通过。局部通过不替代两个原始快照的全量复验。

### Arborist 的包扩展、补丁和工作区原测

- tapIdealRouteA 被引用检查拒绝。mock-registry/lib/index.js 第 1 行需要 @npmcli/arborist，给后续 tarball 读取提供构造器。仅对这三份原测进程的这一实际请求增加导入映射和身份检查。tapIdealRouteB 用原始测试、夹具与快照通过，逐进程调用数见 [进度](../ROADMAP.md)。
- p11apiArbQueryEarly 的完整差分中，上游原版 test/arborist/load-actual.js 的 selflink 在第 53 行与快照不符，glob 链接目标缺少 graceful-fs 等子项，尚未进入 vnpm 重放。相同源码和断言的 baseline215A 复验 60 份上游原测、30 份接入 vnpm 的原测、56 份补充、66 次导入与 88 文件 8,197 个覆盖计数点通过。首次差异保留，尚需复跑整个快照。

### 补测重建队列期间的早期快照复验

- p11apiArbLockEdgeEarlyB 在原 JS 的 labels-13xz6oa9/preview/registry-10 记录 audit 65,283,510 ns、reify 12,813,348 ns、bin:audit:script 77,915,846 ns。同树 labels191B 的 registry-185 又记录 57,686,040 + 13,925,335 大于 71,392,773 ns。原树 labels191C 在 CPU 48–55 通过 142 直接、50 并发、48 预览保存、6 默认 VM 和 18 拒绝。
- p11apiArbQueryNoticesEarly 的原 JS 在 audit-fix-eiov1g7f/registry-275 记录 13,166,441 + 17,208,078 大于 28,818,659 ns。fix214A 在同树通过 87 并发、217 直接、20 关闭、10 离线、7 默认 VM、21 受限开关与 12 并发编辑。上游 workspaces/arborist/lib/arborist/index.js 第 287–288 行在结束第一项计时前调用第二项。两处均保留所有原始字段和计时断言，需完整快照复跑。

### 重建队列中的本地来源

- tapRebuildQueueA 新增的来源提示断言在未按安装形式记录的 resolved 上失败，且未进入添加来源行的分支。rebuildSourceProbe 从固定提交的独立导出调用 getPolicySourceKey，输入 file:./node_modules/local 返回 null，输入绝对路径和加 file: 前缀的绝对路径均得到 file:./node_modules/local。保留相对形式并断言无建议行，给已安装形式核对原来的去重次数，再加入两种名称下的 48 对差分。没有改动上游文件或任何已有快照。

### 配置会话优化之前的 Edge 快照

- p11apiArbEdgeWithScheduleB 的配置原测 test/index.js 在 35 个子测试后达到 30,257.610 ms，config179ScheduleD 的 index.js 和 definitions/definitions.js 均超过原限时。未修改超时、作业数或覆盖率设置。config179ScheduleE 单独在当时有余量的 CPU 24–47、50、58、85–94 运行，同树 17 份、195 次导入、22 份摘要与四项覆盖检查通过，index.js 为 24,359.861 ms。仍需完整复验。

### tar 写入器的原实现耗时

- p11apiArbLockFormatEarlyB 快照运行全量差分时，scripts/check_writer.py 的原版 Node tar 对照进程达到 40 秒限时。保留测试、输入和原超时。writer192A 在同一快照、相同隔离条件下单独执行 check_writer，深层目录 1 例和普通输入 65 例均一致，源目录检查通过。此单项结果不计作全量通过。

### Printable 快照原版的重叠计时

- p11apiArbPrintableWithScheduleB 的原版 audit-fix-63jjwpmn/registry-165 中 audit 和 reify 分别为 37,776,795 和 12,351,366 ns，总和高于 summary 50,108,201 ns 共 19,960 ns。原版先启动 reify 再停止 audit 的顺序见前文。保留原断言，同树 fix180ScheduleA 单项复测通过 79 并发、225 直接、20 关闭、10 离线和 7、21、12 组附加检查。完整复验另计。

### NodeRoot 快照中的原版标签计时

- p11apiArbNodeRootEarly 的 labels-cum10f78/names/registry-12 原版记录 audit 62,572,658 ns、reify 20,906,190 ns，合计超过 bin:audit:script 83,434,439 ns 共 44,409 ns。同树 labels208A 原断言复测通过 143 直接、49 并发、48 预览保存、6 默认 VM 和 18 拒绝替换。保留原始输出与全量重跑要求。

- p11apiArbTreeCheckWithScheduleB 的 labels-8x3tqdfm/registry-149 原版记录 44,668,658 + 30,548,740 超过 73,373,242 ns 共 1,844,156 ns。同树 labels181ScheduleA 通过 140 直接、52 并发、48 预览、6 默认 VM 和 18 拒绝替换，计时约束未变。

- p11apiArbLockDocumentEarlyBB 的 labels-ksish__d/preview/registry-4 原版记录 73,738,872 + 18,695,552 超过 90,486,146 ns 共 1,948,278 ns。labels188ScheduleA 在同树 CPU 76–91 完整复测该入口，143 直接、49 并发、48 预览、6 默认 VM 和 18 拒绝替换通过。后续临时全套验证按可用处理器分配运行，不改测试内容或超时。

### 稀疏目录与原版计时复测

- 在临时项目中令 `renamePath` 回调在移动前失败，随后执行 `rollbackCreateSparseTree`。上游在重命名前把已有文件加入恢复表，清理时原目录项消失。vnpm 仅在移走成功后登记，保留未移动的原件。[对照](../scripts/js/arb-reify-sparse.cjs)记录两份原始文件状态及调用顺序，这一组单列差异。对同级目录共用准备任务，检查父目录后再进入子目录。
- p11apiArbPrintableWithScheduleBB 的 labels-f0bqm68o/preview/registry-13/js 中原版 audit 49,521,224 ns 加 reify 19,699,922 ns 超过总时间 68,309,433 ns 共 911,713 ns。同树 labels180ScheduleB 的 labels-lul9zsdq/preview/registry-5/js 复现 44,297,630 + 25,663,495 超过 69,554,825 ns 共 406,300 ns。labels180ScheduleC 在 CPU 60–67 复测通过 144 直接、48 并发、48 保存预览、6 默认 VM 和 18 拒绝替换，未调整断言。
- p11apiArbNodeExplainEarlyB 的 audit-fix-dn1_dw8c/registry-219/js 原版 40,017,688 + 46,899,252 超过总时间 86,518,069 ns 共 398,871 ns。两份完整差分的失败结果均保留，仍需整套复跑。
- 同树 fix200ScheduleA 在 CPU 60–67 单项复测为 85 并发、219 直接、20 关闭、10 离线，另有 7 默认 VM、21 受限开关和 12 并发编辑通过。计时断言未改。

### Diff 动作快照的打包异步日志

- p11apiArbDiffActionEarly 在 pack-file-_42i79ta/file.jsonl 第 560 行记录额外的 TAR_ENTRY_ERROR 日志，本轮原版大小不符后临时目录 yC1okn 中 data 和 bin.js 的读取报 ENOENT。该快照早于增加空闲检查的提交。同树 packFile220A 完整复测该入口，339 直接、120 失败、33 写入、36 差异与 8 保护通过。保留原始比较与整套失败，待重新跑全套。

- p11apiArbTreeCheckWithScheduleBB 在 config 的 test/index.js 第 42 项后超出 30000 ms，TAP 于 30064.735 ms 报 no plan。同一快照单跑 `python3 scripts/api_tap.py config` 通过原版与候选各 17 个文件、195 次适配器导入和 22 份源码摘要。保留原超时和覆盖率阈值，仍需从头复跑整套。
- P11.12d.9d.31j 初次逐项对照第 160 对中，原版从缓存读到的 @scope/child 先于读取无效清单的 opt 加入结果。并发重读在新增 TAP 的两个夹具中产生另一种顺序。固定原版各用 1 和 4 个 libuv 工作线程测 200 次，缺失的 next 先于带 bin 的 @o/shared，布尔值 false 先于解析失败的清单。候选仅缓存对象，按无 bin、带 bin、没有可用对象三组稳定列出。保留 TAP 的两条原顺序断言，在单工作线程差分中分别断言两侧完整清单和文件不变，计为 2 个已知差异。普通对照仍逐元素比较，未对结果排序。

- P11.12d.9d.31k，解包文件初次逐字节对比发现 cacache 索引时间不同。每次调用保留 `package-cache.jsonl` 里的整份原始缓存和起止时间，逐行验证原始摘要、序列化和本次时间范围，仅在对照中将时间置零并单独验摘要。被禁止的来源须在创建缓存之前拒绝。校验值不符时，两种归档各有一组明确差异，原版先清空旧包且可能在报错后继续写入。初次连续测试中第二次出现前次写出的 dep/lib。现在保留报错时与 beforeExit 时两份项目、缓存记录，再释放夹具。候选在两个时点均不得改变旧包，错误和日志仍须相等。

- P11.12d.9d.31l 第 0 对在原版初始化时已有空缓存，第二侧缺少该目录。现每次先创建空缓存并检查初始状态。补充 TAP 另发现构造器会把缺省的 replaceRegistryHost 回填为 registry.npmjs.org，和调用时清空该值不同。保留空值断言，新增完整的默认值检查，并在两侧增加明确清空的调用。测试中的示例域名只交给受控回调记录，不发起请求。

- p11apiArbIsolatedEarly 在原版 audit-fix-d0ndtvjh/registry-112/js 中计时不满足包含关系，64708875 + 20758937 > 83531433 ns。同一快照定向复跑 fix219A 通过 88 组并发、216 组直接、20 组禁用、10 组离线及 7、21、12 组补充场景。保留原时间断言，整套另行复跑。

- p11apiArbQueryMatchEarly 在 selection-0whah8lk/registry-123 中再次出现计时日志顺序差异。原版的 reify:save 在第 44 行，候选在第 28 行。保留完整输出及原比较。相同快照 picker212A 复跑 483 组选择、72 组数组与标签、6 组输出检查通过，整套需重跑。
- P11.12d.9d.31n 实际转接测试最初将目录为空视为存在外部使用者，原版第 2 组证明这两个条件独立。增加带真实入边的外部用户，把原有目录场景分别与四种引用情况交叉，逐一检查保留条件和完整树。第 22 对中两次独立 loadActual 分别以 x,z 和 z,x 的顺序完成。将两侧的文件系统工作线程固定为 1 后连续复测 4 轮，逐项核对清单、边顺序、对象标识、有效载荷路径与日志。另以受控顺序测试并发、逆序和同时返回的任务，不重排观察结果。

- P11.12d.9d.31q 首版保护用例把 Arborist 构造也放在单条清理日志断言内，reifyTrashA 捕获缓存初始化和清理两条日志。保留独立清理的单条断言，同时复测含构造的完整两条及各字段。开发适配器只对项目内包槽递归清理，命令入口若意外为目录则保留并报告，禁止沿目录链接清理。
- p11apiArbDiffScopeEarly 在 `check_arborist_overlap.py` 仅原版的 clock-q391vrnb/0-2 触发 `reify inside audit`，55989813 + 16220948 超出 72011091 共 199670 ns。保留原计时关系。同树 overlap221A 绑定 CPU 68–75 复跑两种模式共 18 组通过，不计入 vnpm 通过或该快照完整差分。
- P11.12d.9d.31r.1 新增联测 reifyTrashObstacleA 在第 1 对发现旧作用域文件被移到临时名后仍留在 node_modules。原来的独立稀疏树用例都经过回滚，未覆盖移动成功后的清理。现在单独登记移动成功的非目录，复用原路径验证且限定单文件移除。reifyTrashObstacleB 的原 128 对及新增 8 对全部通过，保留原回滚与失败断言。
- P11.12d.9d.31u 最初的 reifyEntryA 与 tapReifyEntryA 把未初始化的 Shrinkwrap 赋给节点，触发两端的 `run load() before getting or setting data`。先在独立对象上 reset，再挂到树上，保留到达结束位置的断言、所有文件与覆盖要求。reifyEntryB 的 288 对在相同的受控装载、保存和步骤回调下逐次核对状态和文件。

- p11apiArbLockDocumentEarlyBBB 在 audit-fix-9ylwua7f/registry-305/js 中触发 `reify inside audit`，8,143,110 + 9,380,787 超过 17,056,740 ns 共 467,157 ns。第一次独立复跑 fix188D 时我提前清理了该快照的编译缓存，导致 test_ports 缺失。已从保存的同一源码重新构建、运行单测并核对文件。fix188E 在 CPU 64–71 复测全部 334 组及 7、21、12 组补充检查通过。保留首次失败和中断记录，整套另行重跑。
- p11apiArbDiffActionEarlyB 在 audit-fix-i9uulm7l/registry-229/js 出现相同计时断言，51,223,034 + 10,726,469 超过 61,526,065 ns 共 423,438 ns。同树 fix220C 固定 CPU 64–71 后通过 334 组及 7、21、12 组补充检查。保留原计时关系，待完整复跑。
- p11apiArbReifyBundles 首轮的 arb-constructor-56qkgxn9 第 1 对中，新增的 Reifier 构造器提前写入 trashList 和 bundledPayloadPaths，改变了自有符号顺序。现统一在 flagsSuspect 之后初始化。未提交的 d.29e 至 d.31v 各阶段同步修正，保留首次失败及原断言。arbRegressionB 从构造器到报告请求的 68 个接口入口通过 88,230 对直接比较、566 组保护和 5 组差异记录。完整快照仍需单独复跑。

- p11apiArbQueryEarlyB 前一个工作区 libnpmfund 通过，临时目录 vnpm-api-tap-d1on8hf0 中的 libnpmorg TAP 达到既有 1,500 秒上限。测试目录已释放，确认无子进程的 TAP 进程仍指向该已删除目录，定向结束后复核已退出。org215B 用同树运行 `python3 scripts/api_tap.py libnpmorg` 通过 6 个文件及 7 份源码摘要。原因尚未确认，保留原时限与完整复跑要求。
- P11.12d.9d.31x 在 tapReportChoiceA 中发现选择器的本地路径回退分支未覆盖，分支覆盖率为 99.99%。补测直接为 file: 请求计算时间窗口的诊断，核对完整错误消息，不更改覆盖率门槛。

- P11.12d.9d.31y 的直接差分覆盖了父级不符合版本条件的情况，独立 TAP 首轮 tapReportGraphA 缺失这一分支。另加不符合条件的真实父节点，逐项检查不进入待办集合、无额外查询、无反向关系和顶层项。

- P11.12d.9d.31z 的 reportRangeA 第 33 对发现命中缓存后新增版本没有写回原数组。现在先向原数组追加，再对载入对象创建过滤、排序后的新数组。reportRangeB 第 520 对中，无效单版本会在版本调查时抛错，此时 updated 已为真。多版本直接在排序时抛错，标志仍为假。Lean 把失败前的标志随诊断送回，CLI 沿用原消息。reportRangeC 复测 522 对和 8 组拒绝通过。对象身份、缓存字节与错误状态仍保留比较。普通组件数据使用固定版本的外部依赖作为对照，摘要由 Node 标准库计算。

- P11.12d.9d.31aa 的 arb-report-cache 用独立临时目录让双方交叉读取同一份缓存。package-cache.jsonl 留存每次原始文件快照，包含路径、权限、链接数和字节。仅在 index-v5 的每条记录核验时间落在操作区间内、原始校验值与序列化字节完全匹配后，将时间置零以比较其余字段。报告记录核对完整键，安装记录仍保留原前缀断言。复用已有文件系统假设，要求操作期间没有其他进程替换已核对的路径。用符号链接临时目录检查拒绝结果和外部文件不变。

- P11.12d.9d.31ab 的 reportCalcA 第 3 对中，缺少 ID 与 null 在内存中分别按字符串作为不同键，经 JSON 数组编码后却引用同一条磁盘记录。复用缓存时保留被记录的描述字段及显式 null，缺失的字段继续使用构造值。reportCalcB 完整复跑 524 对、7 组拒绝通过。读取失败按原逻辑视为缓存未命中、包数据缺失按空版本集合处理，写入失败仍返回内存结果。成功读取后发现 JSON 有误则继续抛出解析错误，测试核对每次调用与错误对象身份。

- P11.12d.9d.31ac 的 reportLoadA 用内存函数接管参考请求时丢失了包数据读取所需的 pickRegistry。改为只接管调用，保留原函数属性。reportLoadB 第 1 对在命中内存时先结束磁盘读取，原版先结束包数据读取。现在同步复用 Lean 的纯请求计划，读写仍按原接口异步执行。reportLoadC 的 320 对逐项比较事件、返回对象、冷缓存和再次载入。tapReportLoadA 报告 mock-registry 加载了参考构造器，未触达原快照。现按调用文件验证该辅助导入指向候选，独立检查路径、次数和原快照读取。
- p11apiArbPlaceConflictEarly 的 labels-5o6_z1oa/preview/registry-28/js 中，48,358,871 + 31,643,940 超过 77,729,547 ns 共 2,273,264 ns。固定 CPU 60–67 的 labels224A 在 labels-cdbuwpnj/preview/registry-23/js 仍复现，66,277,426 + 24,293,113 超过 90,418,638 ns 共 151,901 ns。原版 workspaces/arborist/lib/arborist/index.js 在结束 audit 计时前已调用 reify，它在第一次等待前就开始计时。原断言和失败记录保留，单独复跑不计整套通过。

- p11apiArbPlaceConflictEarly 的 labels224B 固定 CPU 48–55，同树复跑通过直接 143 组、并发 49 组、预览保存 48 组、默认引擎对照和 18 组拒绝。此前两次失败与原时间断言均保留。
- P11.12d.9d.31ad 公开 reify 首轮探索中，reifyPublicA 的第 21 对在原版禁用 packageLock 后保留了未声明包。另测旧文件文本和 extraneous 标志，其余写入仍断言旧目录消失。reifyPublicB 的第 46 对中，linked 策略下无引用的工作区没有在磁盘创建入口。核对树中的工作区标志、锁文件中的链接及物理目录不存在。常规模式仍须读到原始相对链接。reifyPublicC 对六种项目和十二种选项逐对比较图、日志、文件权限、链接数和字节。

- p11apiArbInstallScriptsEarly 的 selection-f2k2x25p/registry-122 中 reify --package-lock-only 的 reify:save 分别在原版第 44 行和候选第 27 行。相同快照的 picker229A 在 CPU 48–55 复跑 483 组、72 组数组与标签和 6 组输出检查通过。原断言不变，完整差分另行复跑。
- P11.12d.9d.31af 单文件诊断 pruneSingleA 直接用 node 启动时未带工作区 tap.node-arg，nock 记录到模拟请求的端口为 80。按照上游配置在隔离副本预加载 scripts/disable-agent-for-tests.js 并设 LC_ALL=sk 后，pruneSingleB 原始 7 个子测试通过。完整 TAP 始终使用原配置。pruneA 第 17 对与 pruneC 第 50 对表明，排除工作区时有普通根边才会限制筛选范围。分别核对未选中旧包内容与无该过滤时旧包被清理。pruneB 和 pruneD 第 29 对的两个目录读取先后不同，导致移除标记顺序不同。新加的 55 对逐项对照将双方文件系统工作线程都固定为 1，连续复测五次，不重排日志、文件或树。默认并发另由原 TAP 及安装入口覆盖。

- p11apiArbScriptIdentityEarly 的 labels-_lnptczr/preview/registry-10/js 中，原版计时 40,124,130 + 22,622,299 超过 56,517,085 ns 共 6,229,344 ns。labels230A 同树在 CPU 48–55 复跑通过直接 141 组、并发 51 组、预览保存 48 组、默认引擎对照和 18 组拒绝。保留原时间断言与完整复跑要求。
- P11.12d.9d.31ai 在固定提交的独立副本中预加载上游 TAP 辅助文件，单独执行 test/arborist/reify-package-extensions.js 的 12 个与 test/arborist/reify-npm-extension.js 的 19 个原始子测试，随后执行原 fixtures/cleanup.js。累计入口继续独立运行整套原测、检查测试与夹具摘要。两份文件分别核对候选 buildIdealTree 语句 15 次与 22 次，另核对包入口、各自的扩展模块与 mock-registry 构造器加载路径。

- P11.12d.9d.31aj 的 patchSingleA 在项目目录同时作为缓存时触发 EUNSAFEPATH，第 1 个子测试尚未解包。保留原 target 对缓存祖先、后代及相同目录的拒绝。新 project 请求仅在缓存确为项目根、绝对路径与项目内的包位置完全相符且与 tmp、content-v2、index-v5 三棵缓存子树均不相交时允许。路径各层和临时目录身份仍由原目录接口核对。若缓存后端改变顶层布局，需同步审查这三个目录。
- patchSingleB 全部 16 个子测试和 validateSingleA 两个子测试通过。累计入口将 t.mock 的 @npmcli/run-script 解析到候选实际加载的 run-script.cjs，验证记录并拒绝在模拟作用域直接装载该文件。其余模块仍使用原 libtap 的 mock 解析。放置在原路径运行的两份测试不需要快照，所有原有快照检查保留。

- p11apiArbScriptPolicyEarly 的 audit-fix-tumsk1jb 中，audit 加 reify 为 40,714,598 + 38,889,301 ns，超过 bin:audit:script 的 79,463,480 ns 共 140,419 ns。相同快照在 CPU 48–55 的 fix231A 通过 334 组、7 组默认引擎、21 组受限开关和 12 组编辑竞争。保留原时间断言，完整差分另行复跑。
- P11.12d.9d.31ak 单文件 isolatedSingleA 的第 34、36 项在根项目和工作区链接项目外的 file: 包后，将外部路径列入待清理目录并被目录校验拒绝。按项目根计算相对位置，恰为 .. 或以 ../ 起始的文件系统子节点不再贡献清理目录，原 entry 和 dirs 拒绝测试保留。新增保护用例分别核对外部目录的内容、文件身份、时间及权限，断言同名的项目内目录仍完成清理。isolatedSingleB 全部 59 项通过，累计 TAP 独立覆盖候选 211 个文件、19,920 个计数点。88 次构树包含 87 次 reify 和 1 次显式 buildIdealTree。
- sweepOwnerA 首轮夹具仅把 dryRun 或 packageLockOnly 放在 reify 参数中，原版实际写入链接。两者由构造器选项控制写盘。sweepOwnerB 对构造器开关继续断言无链接，并另测只在方法调用中提供时的真实链接，逐对比较两端图、文件和消息。

- p11apiArbDiffScopeEarlyB 在计时断言中记录 29,142,274 + 12,157,163 ns，比 41,195,450 ns 多 103,987 ns。同一快照的 labels221C 在 CPU 48–55 复测通过直接 142 组、并发 50 组、预览 48 组、默认引擎 6 组和 18 组拒绝。p11apiArbWorkspaceMap 的 arb-hidden-lock-49uhw6n0 在循环链接 project-166 的 lstat 遇到 ELOOP。同树 hidden235A 的 168 对、6 组拒绝通过，后续隐藏锁夹具已有逐层检查。两阶段均保留原断言并另行完整复跑。
- P11.12d.9d.31al 的 idealSessionB 在缺少传递版本的场景观察到 3 次查询。失败的间接依赖预取不会进入成功缓存，实际解析时再次读取。idealSessionC 对根、传递和正常依赖分别断言查询次数和后续处理次数，核对并发构造器的树与会话身份。
- tapIdealSessionA 在主线程首次直接装载 calls.cjs、channel.cjs 后，两者部分分支未覆盖。将原 tap-exec-channel 前六项逐字迁入[共享通道测试](../scripts/js/tap-shared-channel.cjs)，保留原入口的后两项。两个工作区共同运行前六项和新增两项。tapExecSessionB 通过 27 个文件、98 次导入，tapIdealSessionB 的候选独立覆盖为 215 个文件、20,197 个计数点。
- 额外探索 test/arborist/build-ideal-tree.js。idealSingleA 未提供 fixture_registry 时引擎包缺数据，独立诊断在 350 秒超时。idealSingleB 与 idealSingleC 都使用隔离的本地元数据服务和同一份上游源码，分别在复用前后用时约 725 和 339 秒，各通过 141/142 项，第 139 项因缺版本字段重复请求和错误码不同而失败。单次观察受负载影响，未计入上述 57 个上游文件。

- P11.12d.9d.31am 的 test/arborist/build-ideal-tree.js 第 139 项中，原版先保留缺少 version 的响应，再由放置阶段报告 EINCOMPLETEMANIFEST。候选此前在预取时提前返回 EMANIFESTMISMATCH，重试触发第二次未预期请求。仅在解析依赖边时识别该状态，保留调用方清单的规范化修改，返回冻结的包名记录，不把地址、脚本、依赖交给节点。另对照直接与间接、必需与可选、带与不带作用域和 _id、缺失与空值组合的树、缓存、读取次数、错误及文件。普通打包入口和校验请求保留原匹配检查。
- tapIdealMissingA 在原版与候选两次运行中分别使用上游夹具服务，仍由隔离条件和服务检查约束请求。仅为构树原测中指向 pacote 的导入映射到候选的 arb-ideal-extract.cjs 并核对一次解析，测试内部的 fetcher 仍由原夹具使用。额外逐行核对构树的 1,566 行和隔离安装的 825 行嵌套 TAP 标题、结果与计划，去掉结果末尾的耗时字段，两个完整输出流保留。回调内原有断言也必须实际出现。候选独立覆盖 215 个文件、20,224 个计数点。

- P11.12d.9d.31an 的 rebuildSingleA 第 30、45 项使用上游的 node:fs/promises 回调，按项目中的逻辑路径判断是否抛出错误。原同步检查未经过该回调，删除操作使用的是文件描述符路径。候选改用异步检查，产品中的两项操作均保持父目录描述符开启。仅在测试进程对已替换的 lstat、rm 回调，把仍打开的目录下的单个末级名解析为测试工作区内的完整路径。rebuildSingleB 通过原测试，含原回调内部的断言。
- tapRebuildLiveA 对照脚本调用 29 次、清单 10 次、解包 17 次、描述符转接 6 次和 3 个文件错误（检查 ENOENT、检查 EACCES、删除 EACCES）。原始注入键、生命周期事件数量、快照及嵌套计划分别检查。候选独立覆盖 215 个文件、20,233 个计数点。rebuildLiveCases 对照 640、768、256、224 和 72 对，另有 27 组拒绝和 1 组保留差异。

- p11apiArbQueryEarlyBB 的 test/shrinkwrap.js 第 1,370 行在 loadActual tests 的 selflink 中缺少 glob 下的 graceful-fs、inherits 等子项。独立副本加载的是该阶段的原版 loadActual 与候选锁文件。相同快照的 shrink215C 在 CPU 48–55 重跑原版 60 份、接入候选的原测 30 份及补充 56 份通过，未改断言。保留完整差分复跑要求。
- P11.12d.9d.31ao 的 reifySingleA 在第 49 项第 6、7 个子测试中未触发上游 node:fs/promises.mkdir 的失败注入。改用逐层异步 mkdir，不允许递归创建绕过分量检查。父目录仍在操作期间保持打开。若某层创建成功而下一层失败，回滚时仅清理已登记的首个新目录。另见[竞争测试](../scripts/js/tap-arb-reify-path.cjs)与[回滚测试](../scripts/js/tap-arb-reify-sparse.cjs)。第 54、57、63、73 项还发现全局安装目录选择不同。第 106 项自定义来源在检查元数据时提前报错，末尾 8 项未执行。该诊断不计入接入上游测试数。
- tapReifyMkdirA 原测和补充测试全部通过，含目录创建竞争与回滚的 4 个新子测试。候选独立覆盖 215 个文件、20,266 个计数点。

- P11.12d.9d.31ap 的 reifyGlobalA 首对比较中，双方的 ideal.path 与 ideal.top.path 都指向还未创建的全局包，导致候选以空相对路径调用了本地目录检查。现在从库目录检查全局顶层包和它的嵌套依赖。普通本地安装仍用原顶层目录。
- reifyGlobalB 完成首对真实写入，HTTP 缓存命中的日志分别耗时 0 和 3 毫秒。新加的离线对照在同一进程给双方设置同一固定 Date.now，保留所有原始消息，包括 0ms 与命中标签。独立 TAP 仍使用实际时钟。reifyGlobalC 双方的命令冲突信息均为 EEXIST: file already exists，错误码单独为 EEXIST。reifyGlobalE 逐项断言错误文本、属性描述符、命令路径与错误码，覆盖 20 对直接比较及 17 组拒绝。
- tapReifyGlobalA 累计通过 59 个上游测试文件、162 个补充文件及 4 个树消费复测文件。新增顶层与嵌套目录同时创建并回滚、拒绝不同顶层包名两组。候选独立覆盖 215 个文件、20,271 个计数点。

- P11.12d.9d.31aq 的 globalBinA 首次移除普通全局包时，库目录与命令目录互为兄弟，原移动规则拒绝命令路径。新入口只使用全局顶层节点报告的命令或手册页，登记原路径和内部生成的临时名。移动和移除时要求链接文本在原目录解析到对应包内部，非目录描述符操作、普通文件、第三方链接或目标已占用时不覆盖。目录身份、系统调用之间文件可能变化的时序与读写结果由主机负责，未证明整个文件系统操作具有原子性。
- globalBinB 和 globalBinC 对照 24 对普通、作用域、多个命令、手册页、缺失链接、更名以及更新中的回滚。沿用临时前缀和固定时钟，核对图、回滚中途与最终文件、日志和错误。额外 24 组拒绝覆盖路径、外部内容不变与参数形状。globalBinCases 原规则下的移动、清理、失败处理和公开安装也分别复测。

- tapGlobalBinA 累计通过 59 个上游文件、163 个补充文件及 4 个树消费复测文件，独立覆盖 216 个文件、20,380 个计数点。补测手动清理、重复移除、缺少父目录、临时名占用及不匹配的回滚请求。
- p11apiArbWorkspaceDisk 的 selection-9dklmq0z/registry-123 与同树在 CPU 48–55 的 picker237A（selection-oiok8lh4/registry-123）均在原版第 44 行、候选第 27 行观察到 reify:save。picker237B 在同一主机负载较低的 36 个逻辑核上原样复跑 483 组、72 组数组和标签、6 组输出检查通过。保留原始日志、比较和完整复跑要求。

- p11apiArbPlaceConflictEarlyB 在 audit-fix-6zt0su1o/registry-210/js 记录 31,937,745 + 18,693,975 ns，比外层 49,889,021 ns 多 742,699 ns。保留原始结果和时间关系断言。同树 fix224C 在主机较空闲的 36 个逻辑核上复测 75 组并发、229 组直接、20 组禁用、10 组离线、7 组默认、21 组开关及 12 组编辑竞争全部通过。仍需原套件重跑。
- P11.12d.9d.31ar 的 idealLocatorA 在依赖元数据中遇到 SSH 的冒号形式时报 ERR_INVALID_URL。idealLocatorB 和 C 使用固定缓存的包文档比较调用、包内字段、完整图和目录。只为依赖树读取保留原始定位符。要求包名、标识、版本槽一致，拒绝 NUL，重新解析须得到同一 Git 来源。普通打包与启用验证的路径继续使用原归档计划，不在此步骤创建下载任务。验证只用合成的包文档和本地文件，未连接 Git 服务。
- idealLocatorCases 含新用例 64 对、15 组拒绝，并复测缺少版本、读取会话、来源分发、入口、包文档和打包清单。tapIdealLocatorA 通过上游 59 个、补充 163 个及树消费复测 4 个文件，覆盖 216 个文件的 20,394 个计数点。tapPackLocatorA 通过 libnpmpack 原 12 个文件。reifySingleB 已通过回滚、全局安装和自定义 Git 子例，但含无法解析的 tarball 文本的 3 个组合报 ERR_INVALID_URL，后续 8 个顶层用例仍在队列。单文件运行也未满足完整套件才会发出的 engine-specifying-test-package 夹具请求。未计为完整套件通过。

- P11.12d.9d.31as 的 idealDamagedA 在第 19 对发现含数字的普通文本能被宽松版本解析器读成范围。idealDamagedB 同样检查这一输入。仅当记录中的文本含空格、无路径和协议分隔符、无控制字符、无法作为归档 URL，且参数解析结果为无效标签或严格版本范围语法拒绝的宽松范围时，依赖计划才保留原值并把下载目标设为空。reify 仍经 registryResolved 与已有损坏节点分支处理，不按版本重试。主机 URL 库语义由实际调用对照。
- idealDamagedCases 在离线缓存中测试普通和作用域包、可选依赖、三种主机替换选项和建树、只写锁及安装。核对树、缓存次数、完整目录快照与警告。72 对、21 组拒绝通过，并复测依赖定位符 64 对、缺版本 48 对、读取 114 对、建树入口 288 对、节点安装 768 对和公开安装 72 对。tapExecPackLocatorA 依序通过 libnpmexec 和 libnpmdiff。
- reifySingleC 在第 24 项启动本地 vnpm-api 时与重新链接重合，得到 ENOENT，保留日志。第 106 项及其中主机替换的三个失败组合已通过。整文件须在复制可执行文件的独立测试目录重跑。

- P11.12d.9d.31at 将 test/arborist/reify.js 原文件加入 [Arborist 适配套件](../scripts/api_arb_tap.py)，保留 114 个顶层计划、嵌套断言和所有快照。固定导出中原版、候选共同保留第 94 项由上游声明的大小写敏感文件系统条件跳过。libtap 的替身仍由原测试创建。记录 14 次替换和 45 次解包请求。测试包裹的 17 次实际委托必须以同一参数、路径和选项对象进入 vnpm，且每次至多委托一次。其余解包由原测试断言并返回。夹具构造和原测试用的包内容读取仍由原测试完成。
- reifySingleC 在第 24 项中断时观察到 18 次目录冲突、共 37 次 I/O 异常，不能从这个样本推断每轮并发顺序。保留该调度的确定性复现和 6 个错误轨迹反例。实际运行另按每次 mkdir 开始和完成、路径、设备、inode 查找同一时间段内唯一的成功创建，逐条核对 EEXIST。另 19 个固定异常的类型和次数单独核对。tapReifyLiveA 的候选 223 个文件执行完成，但新记录器也在 rebuild 中多转换了一次 mkdir 参数，原断言要求 6 次而记录了 7 次。已限定记录器的适用范围，原断言仍检查 6 次。tapReifyLiveB 的独立目录少了 locales/sk，原版 rebuild.js 的 saved script results 快照多出 shell 警告，复测按本文既有步骤复制地区数据。
- tapReifyLiveC 原版 60 个文件，候选 60 个原文件和 163 个补充文件。单独检查候选 216 个 JS 文件的 20,397 个计数点、259 次导入、4,885 份源码摘要、12 份原快照，另跑 4 个树消费文件。建树、重建、安装、隔离模式分别比较 1,566、656、1,504、825 行嵌套 TAP。目录记录 7,796 次调用、20 次冲突和 2 次注入异常。检查器保留两份 TAP 和逐条调用记录到 .lake/build/differential。只读的 npm 参考库不存放任何产物。
- p11apiArbVirtualEdges 的 repair-errors-aqqe6o6v/registry-20 在原版首次归档读取报错后才打印第二次 POST 的响应。候选在归档前打印，原顺序窗口断言失败。同树 repair238A 原样复跑通过 224 组、两组各 24 个并发响应和 27 项必需脚本失败。p11apiArbIdealRequests 的 timing-zd63odhn/normal/62/lean 记录第二次构造 92,297 ns 大于 idealTree:init 的 83,668 ns。timing257A 对照 364 个成功、4 个缓存缺失及 60 个失败和回滚通过。
- p11apiArbWorkspaceMapB 和 p11apiArbQueryEarlyBBB 的候选 libnpmexec test/registry.js 在 30,394.987 和 30,136.426 ms 超时。exec235B 与 exec215D 各自使用原快照、原 30 秒限制、空闲较多的 36 个逻辑核，复跑 libnpmexec 全部 26 个文件和覆盖率通过。以上四个快照保留失败原始记录，均须再过完整差分。

- P11.12d.9e 在 [workspaces](WORKSPACES.md) 增加双进程完整导出对照，保留原清单生成的核对。检查名称、参数数、是否构造类、访问器、描述符标志、成员顺序、符号、引用和原型层次。仅允许开发包的 private 为 true、版本与 lakefile.toml 一致。独立保存两端 JSON 和标准错误，12 组受控改动要命中指定比较分支，含 JSON 中的 false 与 0。未比较包内局部符号的身份、通过闭包间接持有的对象、深层导入或类型声明。
- arbPrototypeCases 通过构造器 4,383 对、建树入口 288 对、实际树 155 对、安装读树 960 对、安装入口 288 对、公开安装 72 对、裁剪 55 对、去重 1,024 对和报告 1,408 对。exportsCases 复测 Node 与 Link 的 12 组共 76,591 对、64 组保护性断言，以及配置库 10 组共 3,011 对、81 组保护性断言和两组已知差异。
- workspaceTapA 按 libnpmfund、libnpmorg、libnpmteam、libnpmaccess、libnpmsearch、libnpmversion、libnpmpack、libnpmdiff、libnpmpublish、libnpmexec、config 顺序用 [api_tap.py](../scripts/api_tap.py) 复跑。118 个文件中原测 41、补充 77。tapExportsA 用 [api_arb_tap.py](../scripts/api_arb_tap.py) 复跑原版 Arborist 60 个文件，候选 60 个原文件和 163 个补充文件，另复跑 4 个树消费文件。独立覆盖检查 216 个 JS 文件、20,408 个计数点，校验 259 次导入、4,885 份摘要与 12 份原快照。7,820 次目录创建包含 44 次并发冲突、2 次注入失败。保留原有条件跳过、Node 弃用与监听器警告。已知差异仍按各节分别跟踪。
- p11apiArbVirtual 的 audit-fix-6f2j0om5/registry-0、p11apiArbActualPaths 的 audit-fix-5uqgwgdp/registry-211、p11apiArbIdealManifest 的 audit-fix-7mp25wcj/registry-76 均在原版两段计时相加后超出父计时，分别多 823,028、132,349、2,536,020 ns。未调整计时关系或删除用例。各自原快照运行 fix239A、fix240A、fix260A 通过 334 组和 7、21、12 项附加检查，保留原失败记录并重排完整差分。

- P11.12d.9e.1 的 reifySessionBefore 在缓存命中日志观察到 0 和 3 ms，reifySessionFixedA 的并发末两行顺序不同。依照全局安装测试给两端相同 Date.now 输入。串行试验在两端通过同一个 reifyNode 扩展点排队，16 对保留日志的逐行比较。另 4 对不干预调度，原始日志按顺序落盘。除最后 N 行缓存命中外，所有输出、文件与树逐项对照。末尾须恰有 N 行，逐个核对包名、归档、日志类型、时间和次数。未把任意的命中顺序计为逐行相等。reifySessionRunB 将根节点的目录名误当成清单名，最终以独立目录中的 root 为项目路径并同时断言名称、清单与路径。
- reifySessionFixedB 和 reifySessionRunA 在建树后观察同一组 0、1、3、8 个本地归档。普通和不保存清单的安装中，单次 JSON 进程原为 0、2、6、16，改后分别为 0、1、1、1 个有序通道。预演和仅写锁均为零。该计数不含理想树、同步调用和归档字节读写。reifySessionCases 复跑两次 16+4+8 组并回归建树会话、公开安装、入口、全局、损坏字段、报告、裁剪与去重。并发安装通过真实工作进程核对错误对象、通道隔离和收尾后的单次请求。
- tapReifySessionA 复跑 60 个原文件、163 个补充文件和 4 个树消费复测，216 个文件共 20,411 个计数点通过。reify.js 耗时从 tapExportsA 的 543,782.255 ms 到 430,175.895 ms。机器负载与创建目录的并发顺序不同，两次单独运行不足以计算稳定加速比。

- P11.13a 的 shellLayoutBefore 在 MSYS 默认设置下，候选多调用一次 cygpath。launcherShellA 用固定导出的 bin/npm 和 bin/npx 与 vnpm 启动器在相同路径分开执行，借用 test/bin/windows-shims.js 的安装布局。在 Linux 用受控 node、node.exe 和转换器核对每端完整路径、转换请求、参数边界、二进制标准输入、标准错误、退出和项目文件。两端样本明确分别要求 node_modules/npm 和 node_modules/vnpm。检查空环境变量、符号链接、目录含空格与引号、非 ASCII 参数、换行、转换失败及同目录 Node 优先级。
- 128 对 MSYS/Cygwin 检查含 npm、npx 各 4 种布局、8 种环境和两种转换结果。另 16 项 WSL 只查 vnpm 的分派，32 项通过相对链接走源码分支。未在 Windows 上执行 cmd、PowerShell、MSYS 或 Cygwin，也未在 WSL 中运行 Windows 二进制。原版 WSL 用 node -p 和 npm-prefix.js 两次查找前缀，vnpm 启动器经 npm-shim.js 选择目标。

- P11.13b 的 launcherSelectBefore 中，直接目录缺少可执行文件、lib 目录仅有不可执行文件，原实现仍返回后者。新增执行权限判断与 npx 独立入口核对。launcherSelectAfterA 的测试分派将名称为 npx-cli.js 的 shim 参数误识别成路径，已将测试专用 shim- 前缀放在扩展名判断前。保留原路径、命令与状态断言。launcherPrecedenceB 的 198 组各检查 prefix 返回的精确 JSON 和独立的实际执行，涵盖 9×9 组目录组合与两个命令，另 36 组核对 PREFIX、用户配置和非标准命令。与原有 48 项前缀选择、271 项 CLI 和模块用例分开计数。
- p11apiArbScriptPolicyEarlyB 在原版 audit-fix-030migow/registry-298、同树 fix231B 的 audit-fix-nm6zivaj/registry-325 分别超出父计时 2,027,609 和 113,166 ns。原样复跑 fix231C 在 CPU 64–71 通过 334 组及 7、21、12 项附加检查。p11apiArbConsumerTap 的原版 labels-ntzz0hyn/registry-139 超出 2,641,869 ns，labels242A 在 CPU 70–77 通过 192、48、6、18 组。保留失败记录与比较关系，均另排全量复测。

- P11.13c 的 launcherPlatformAll 先用 Node 编译未改写的发行 JS 文件。注入接口只在测试进程内记录文件探测、参数、环境和信号。Node 路径库分别用 posix 和 win32，验证 84 项前台子进程、60 项前缀与执行、24 项缺失安装和 16 项错误。另 18 对通过控制预加载器在第一次 Node 启动时移除 execve，真实 spawnSync 比较原版与候选的标准流、退出、信号和文件树。原有入口和前缀检查均保留。这些模拟不涉及 Windows 内核或 shell 解析。
- releasePrecedenceA 在 Linux x86-64、Node v24.21.0 下运行 [package_release.py](../scripts/package_release.py) 和 [check_release.py](../scripts/check_release.py)。vnpm-0.1.0-linux-x64.tgz 含 1,240 个清单文件项，共 15,415,743 字节。产物及两次复建的 SHA-256 均为 `a3bb874235032c01d95a0d01ebb01bc586e46417301bc1c617b66baca620d700`。本机 shell 进入隔离环境时报告一次 /etc/bashrc 的 BASHRCSOURCED 未定义，保留外围日志。安装测试子进程使用独立环境。两端执行全局安装、重装、删除，项目安装、ci、删除。原位置和迁移后共 12 轮，每轮核对 17 项。摘要只标识本轮私有包，不要求后续构建修改源码后仍使用该值。

- P11.13d.1 的 distSmokeA 依次在固定导出、开发入口与 P11.13c 的安装产物执行 [smoke.py](../scripts/smoke.py) 的 --fixture-registry 模式。每轮跑完 7 个文件并退出 1，均保留 install-links-package-lock-only.js 的原有 TODO。large-install.js 有锁分支缺 zod-to-json-schema-3.21.4.tgz，无锁分支缺 @emotion/react 元数据，回环服务返回 E404。1,306 个位置对应 1,178 个 URL，固定提交的 773 个 tar 及压缩归档仅有摘要匹配其中 109 个。三轮记录的 GET 数分别为 1,392、129、129，不能据此认定失败路径相同。
- [benchmark.py](../scripts/benchmark.py) 的 assembleCompareA 通过原锁与构造磁盘两组 ls、1/32/128/256/1,306 个本地包的 ci。新规模使用互异的内容和完整性字段。对照进程状态、原始输出和含隐藏锁、老目录、缓存的文件树，沿用缓存记录的时间、摘要和原文检查。独立验证两个锁存在、老包已移除、所有包的名称、版本和入口字节。禁止生命周期、审计、资助查询和外部访问。largeInstallProbeA/B 在优化前后用相同本地归档去掉根锁，vnpm install 仍超出 check_reify.pair 原有的 40 秒。单次 256 包诊断（flatPerfA、flatPerfC）约 10.31 与 2.55 秒，含采样开销，仅用于定位。
- p11apiArbIdealEdge 的原版 labels-s51ajars/preview/registry-2 中 reify inside audit 的两个子计时合计 68,382,077 ns，超过父项 68,316,694 ns。同树 labels262A 在 CPU 67–74 完整复跑通过 192、48、6、18 组，保留失败和全量复测。

- P11.13d.2 的 orderDiffA 依次通过 [check_ideal.py](../scripts/check_ideal.py) 的基本、peer、上游快照、约束和显式请求组 110、576、96、110、192 个用例。1,306 个本地包的 ci 对照继续通过，移除根锁的 install 仍在 vnpm 侧触及 40 秒限制。flatPerfD 的 256 包诊断约 1.90 秒。保留失败与原限制。

- P11.13d.3 的 pathGraphA 通过依赖声明、有效性、树、标志、覆盖和关系 1,080、2,876、224、524、162、632 组，place 75 与 1,944 组，placement 50 与 2,592 组，理想树 1,084 组。pathLargeA 使用 P11.13d.1 的本地归档，有锁 ci 和无锁 install 对照的退出、两路原始输出和全部 10,946、10,948 项文件快照一致。两次分别添加 1,306 个包。合计耗时约 5.1、49.4 秒，含两端进程、用例创建和快照采集。各子进程仍独立执行 40 秒限制。快照总数包含缓存目录，可能因内容摘要不同而变动。
- p11apiArbPlaceConflictEarlyBB 的原版 audit-fix-h_ma7c20/registry-18 两个子计时之和超出父项 4,888 ns。同树 fix224C 在 CPU 68–75 通过 334 组及附加 7、21、12 项。原日志和断言均保留，另排全量复测。

- P11.13d.4 的 memoGraphA 复跑 P11.13d.3 全部 11,243 组和 benchmark.check_workloads。新增完整无锁 install 与本地 ci 使用相同初始项目，仅删除项目锁并变更命令。memoRepeatA 三轮均完整比较两端状态、原始输出及磁盘，npm 进程约 9.122、11.016、10.222 秒，vnpm 约 14.486、13.015、13.033 秒，含隔离启动器。memoRSSA 在相同规模另设 NODE_OPTIONS=--max-old-space-size=500，用 [measure.c](../scripts/measure.c) 等待目标进程，峰值 641,076 和 319,168 KiB，10,948 个快照项及原始流相同。Node 参数不限制 Lean 进程，也不限制整个 Node 进程的 RSS。以上是并行负载下的观察值。
- p11apiPackWindows 的原版 repair-errors-qks5xnqd/registry-57 父计时比子项之和短 444,094 ns。原样复测 repair267A 在 CPU 67–74 通过 224 组和两类各 24 组附加检查，核对 27 项必需脚本失败。保留断言，另排全量复测。

- P11.13d.5 的 seedCompareA 通过 1,084 组理想树及全部 benchmark.check_workloads。seedRSSA 复用 P11.13d.4 的 1,306 个本地归档、Node 堆参数及计量口径，两端文件、原始输出和退出相同，npm 约 14.343 秒、605,660 KiB，vnpm 约 9.889 秒、319,072 KiB。单轮数据不等同于稳定性能保证。
- p11apiArbVirtualEdgesB 原版 labels-ztzem8b8/registry-29 的子计时之和超出父项 329,809 ns。同树 labels238B 在 CPU 66–73 通过 192、48、6、18 组，保留原断言与全量复测。

- P11.13d.6 的 edgeCompareA 通过 P11.13d.3 的 11,243 组和所有规模用例。edgeRSSA 开启相等边复用，沿用前一轮测量口径，vnpm 峰值 212,764 KiB、耗时约 10.00 秒。edgeRSSB 同时复用完全相等的声明，峰值 91,352 KiB、耗时约 12.57 秒。与 seedRSSA 的 319,072 KiB 比较，两项合计节约约 71% 的峰值。各轮 10,948 个快照项及两路原始输出、退出码均相等。单轮用时会受共享环境影响。

- P11.13d.7 的 largeBenchmarkA 运行 [benchmark.py](../scripts/benchmark.py) --samples 9，额外检查 176 条记录的状态、逐对原始流以及冷热缓存标记。完整表和目录见[性能记录](PERFORMANCE.md)。
- p11apiArbWorkspaceDiskB 的原版 audit-fix-_8hu5_j_/default-engine/registry-5 子计时之和超出父项 357,043 ns。同树 fix237B 的 audit-fix-0y34cpwp/default-engine/registry-6 与 fix237C 的 audit-fix-zw1ls7qb/registry-202 分别超出 910,635 和 1,040,078 ns。fix237D 在 CPU 72–77、79、81 通过 334 组和 7、21、12 项附加检查，另排全量复测。

- P2.1 首次在 numberPilotA 的 96 个样本中观察到 30 处差异。包括把 9007199254740993 保留成原整数，把 1.8e308 当作有限值，以及把下溢到零的浏览器开关判为真。numberPilotB 全部匹配。numericFullB 在回环和无可用接口下各通过原 7,331 组选项、384 组时区和新增 2,662 组数字。cli.values 和 JSON.stringify 原始文本分别比较。新增组含 148 条各类正负样本、2,098 个精确二次幂、196 条中点与 220 个多进制整数。
- 配置读取、两类本机地址、写入、各类型写入、合成认证、编辑器、掩码、数字和校验分别通过 353、141、141、67、557、54、13、208、252、191 组完整 CLI 比较。另做固定种子 23122026 的离线抽样 numberRandomA，比较 12,000 个混合字面值，含二进制浮点的精确展开、短表示、随机中点和三个整数进制。抽样独立于默认套件。
- p11apiArbActualPathsB 的原版 audit-fix-_0codjuu/registry-93 子计时之和超出父项 951,394 ns。fix240B 在 CPU 69–76 复跑原样 334、7、21、12 组通过。保留失败与全量复测。

- P2.2 对应 workspaces/config/test/parse-field.js 的 date is parsed、node_modules/nopt/lib/type-defs.js 的 validateDate 以及 workspaces/arborist/bin/lib/options.js。datePilotA、datePilot2 发现未识别的英文日期和错误接受的非 ISO 带 T 时间，修正后 dateProbeAllA 在六种设置各通过 272 组。固定种子 20261223 的 dateGeneratedA 中 9,640 组有 53 处差异，越界错误丢失输入原文，或在 12:60 后错误消费后续数字。dateGeneratedB 原组全部通过。
- [默认选项检查](../scripts/check_options.py)保留这批组合并扩展为六种设置。datesFullB 在回环和空网卡环境各通过 7,331 组普通、2,662 组数值、1,842 组日期和 14,460 组生成输入，比较结构、原始 JSON 文本和错误事件。[配置 CLI](../scripts/check_config.py)通过 384 组日期、353 组读取、两组各 141 个本机地址、67 组写入、2,015 组类型写入及原有 54、13、208、252、191 组，共 3,819 组。datesArbA 通过 4,909 组独立参数和 630 组开关。dateBT 完整构建、单测和证明清单通过。
- p11apiArbPlaceConflictEarlyBBB 与 p11apiArbConsumerTapB 分别在 libnpmexec 原测 test/registry.js 30,272.347 和 30,414.451 ms 超时，分支覆盖率 99.84%。exec224D 和 exec242B 在各自相同源码上单独复跑均通过 26 个文件、98 个导入、30 份摘要及原 100% 覆盖率。后续降低额外并发并错开启动，保留原门槛。
- p11apiArbScriptPolicyEarlyBB 的 labels-x13yctf8/registry-135/js 中原版两个子计时 86,522,535 和 23,265,971 ns 合计超过父项 107,554,543 ns 共 2,233,963 ns。labels231C 用 CPU 68–75 同树复跑通过 142 直接、50 并发、48 预览保存、6 默认 VM 和 18 拒绝替换。
- p11apiArbIdealFinish 的 selection-et8a61k8/registry-123 仅 timeEnd reify:save 的输出时序不同。原版在 POST 后的 packumentCache 行后，vnpm 在 POST 响应前。picker246A 用 CPU 64–71 同树按原比较通过 483、72、6 组。以上失败均留原始日志，单项复跑不代替整套差分。

- P2.3 对照 node_modules/nopt/lib/type-defs.js 的 validateUrl 及 test/lib/commands/config.js 读取、写入。urlProbeA 的 registry、proxy、https-proxy、init-author-url、init.author.url 各有 69/100 处差异。修正路径和地址后 urlProbeC 各剩 8/163 处国际化差异。urlProbeE 各 415 处全部匹配。另补 672 个韩文组合，urlSyllablesA 有 324 处归一化差异，urlSyllablesB 全部匹配。urlFuzzA 的 3,159 个域名有 16 处差异，urlFuzzB 剩 9 处，urlFuzzC 使用种子 20261223 至 20261228 共 44,155 组域名与路径，全部匹配。原生成输入逐条与仓库内生成器复核。
- urlBT 完整构建、测试和证明清单通过。urlFullA 在回环和空网卡各通过 7,331 普通、10,106 URL、2,662 数值、1,842 日期和 14,460 生成日期。另有此前 3,819 组 CLI 和新增 720 组 URL 命令，比较命令行、配置文件、环境变量、插值和写回。仅以字符串为输入，未向地址发请求。默认检查重建 9,557 个单码位区间和 961 个规范组合，逐字节比较生成文件。字符映射及方向、连接属性从本机 Node 的标准字符及 URL 操作提取，属于外部参考数据。
- p11apiArbIdealRequestsB 的 audit-fix-ndulx4ui/registry-298/js 中，原版 6,073,901 加 9,852,166 超过 15,613,454 共 312,613 ns。fix257B 在 CPU 60–67 复跑 79 并发、225 直接、20 关闭、10 离线和 7、21、12 组补充用例通过。p11apiArbIdealManifestB 的 audit-fix-ha53798f/registry-273/js 中，9,661,355 加 44,481,352 超过 51,896,851 共 2,245,856 ns。fix260B 用 CPU 72–79 复跑 83 并发、221 直接和其余相同组数通过。两次均保留原比较、原输出及完整重跑要求。

- P2.4a 对照 node_modules/ini/lib/ini.js、workspaces/config/lib/index.js、test/lib/commands/config.js。iniCoreA 在原有转义父节下再添加子节时漏掉子节，iniCoreInspect 定位到两份文档。保留这两项并改正改名后的引用。iniCoreB 通过 1,988 份的有序 JSON 与去首尾空白后补换行的保存结果，iniCoreBT 通过构建、单测和证明检查。iniPilotA、iniPilotB 各对照 66 份文件的 get、list --json 和 set，差异从 85/198 降到 32/198。iniRandA 另有 84/5,000 份混合分节差异，iniMinA 缩小到数组下标、数组嵌套层和转义别名。
- p11apiArbPlaceConflictEarlyBBBB 的 clock-zzw7ucwo/0-0 是仅运行上游的时钟探针。事件相交 1,265,061 ns，日志两段 56,326,492 与 18,306,207 ns 合计比外层 74,618,870 ns 多 13,829 ns，原断言失败。保留原始日志及断言。overlap224E 在相同快照的 CPU 66–73 上按原命令分别通过默认与预编译两组各 9 项，只计上游复测，另排完整复测。

- P2.4b 的 iniRandB 留下 7/5,000 份差异，iniMinB 找到 [a.b]、[a\\.b]、[a\\.b.z] 的先后顺序。iniDataD 保留原 1,988 份和种子 20261223 的全部 5,000 份，另补 10 个边界输入，通过 6,998 份。iniMoreA 另对照种子 11 至 15 共 25,000 份通过。iniArrBT 构建、单测和证明清单通过。iniLimitB 通过 9 组负数、非数和小数长度命令，另单独核对 12 组超出额外空位额度的项目、用户和全局配置失败时退出码、完整输出、文件内容与权限，不对原版执行大规模展开。iniSlotsPilot 的两组正常数组 get 仍只输出末项，待命令层处理。

- P2.4c 的 p2iniLayers 在 [check_rebuild_scripts](../scripts/check_rebuild_scripts.py) 第 208 项（从 0 开始）失败，rebuild349B 和后续开发树复现。项目配置 `allow-scripts=p` 被读为数组，旧策略只消费标量，导致应运行的三项测试钩子被阻止。对照 `lib/utils/resolve-allow-scripts.js` 和 `workspaces/config/lib/parse-allow-scripts-list.js`，按层展开列表后仅接受字符串。rebuildPolicyC 保留原 408 组并增加项目、用户、全局、逗号、数组、优先级和严格模式 68 组，476 组通过。
- P2.4c 的 iniPilotC 剩余 2/198，均为 tag 分节导致写入前无法转为文本。iniSectionsA 的 40 个键与 5 条命令有 60/200 处不同，涉及原始读取、校验、对象警告和不可迭代依赖类型。iniPilotD 的两组通过。iniDisplayA 另有 5/264 处普通 get 的数组形状差异，恢复检查后的数组后 iniDisplayB 全部通过。iniEnvA 发现嵌套列表导出需递归使用双换行，iniEnvB 通过原有 116 和新增 60 组全量环境对照。
- iniLayerBT 构建、测试和证明清单通过。iniFullB 在回环与空接口分别核对 36,401 组选项，原配置命令 4,539 组、INI 文档 6,998 份、配置文件 668 组命令、9 个非法长度命令、12 个仅 vnpm 的超额拒绝以及 176 组环境检查通过。命令比较退出与信号、原始两路输出和文件系统快照。
- p11apiArbActualPathsBB 的 labels-ol428azr/preview/default-engine/registry-1/js 中上游子计时为 60,739,467 和 18,943,027 ns，合计超过外层 79,628,851 ns 共 53,643 ns。同树 labels240C 在 CPU 63–70 复跑通过 143 组直接、49 组并发、48 组预览保存、6 组默认引擎和 18 项拒绝。保留失败和原断言，另排全套。

- P2.5a 依据 lib/npm.js 加载后的 scope 设置、workspaces/config/lib/definitions/definitions.js 的 scope.flatten 和 workspaces/config/lib/index.js 的 set、save。scopesA 有 28/120、scopeExtrasA 有 24/60 处差异。初次 scopeBuildA 在 Dispatch 缩进错误退出，scopeB 用旧二进制运行的 68/432 仅作基线。scopeBuildB 成功后 scopeC 相同 432 组完整通过。新增 Tests/Edit.lean 的结构体缩进修正后，scopeBT2 构建、单测及证明清单通过。
- p11apiArbRebuildQueue 的原版 tarWriter 进程达到 40 秒超时，保留失败和时间限制。相同快照 writer275A 单独复跑通过 1 个深目录和 65 个常规输入，另排完整差分。

### P2.5b 配置修改的目标和空值

- 对照 workspaces/config/lib/definitions/definitions.js 的 global、location，workspaces/config/lib/parse-field.js 和 lib/commands/config.js 的 set、delete、edit。上游把全局标记清为 false 时不恢复先前的 location。错误来源、无效键、未定义值与后续校验的错误顺序会影响命令输出。
- 早期对照的 138 组位置中有 41 处不一致，320 组 undefined 中有 118 处不一致。扩展后又复现位置未定义并在第二项指定未知键时的错误顺序。全部保留在 [check_ini.py](../scripts/check_ini.py) 中。编辑器使用 /bin/true，检查两个输出流、状态、文件字节和权限。
- 修复后配置专项 6,361 组命令、两轮各 36,401 组类型及选项比较、6,998 组 INI、176 组环境导出、URL 表及 12 组仅 vnpm 的稀疏数组拒绝用例通过。完整仓库差分单独核对。

### P2.6a 默认路径的来源和解析

- p2windowsPaths 全量差分中 40 组 `config list --json` 唯一差异为安装目录推导的 `node-gyp` 绝对路径。原测试运行的是构建目录的 vnpm 和导出目录的 npm，两个安装根不同。现在把同一可执行文件复制到临时导出的 bin 下，完整比较 307 组，另按原布局复跑原有 67 组。所有断言逐字节核对，未替换路径或配置项。终端和依赖配置所用的安装路径也须一致。
- 参考 workspaces/config/test/index.js 的 finding the global prefix、workspaces/config/lib/index.js 的 loadGlobalPrefix、loadDefaults、load 以及 lib/npm.js 的 globalDir。prefix 先由平台和环境决定，随后被当作路径类型解析。空 PREFIX 不能遮蔽 DESTDIR。暂存目录拼接先按 path.join 化简，再做变量展开，最后按 path.resolve 取绝对路径。
- [默认值测试](../scripts/check_env.py)逐项比较 c.globalPrefix、默认层 prefix、globalconfig 和 global-ignore-file。覆盖两组平台参数、4 个可执行路径、3 个家目录、14 个 PREFIX 和 11 个 DESTDIR。3,696 组通过，原 176 组环境导出仍通过。未访问测试目录外的用户配置。win32 参数仅改变上游显式处理的平台条件，宿主的路径模块仍为 POSIX。
- [prefix 与 root](../scripts/check_cli.py)扩展 240 组后共 307 组，含覆盖前缀后实际加载的全局文件和两套来源，比较原始输出流、状态、文件内容与模式。

### P2.6b Windows 配置路径

- lib/npm.js 的 localDir、globalDir 和 workspaces/config/lib/index.js 的祖先目录、默认前缀由 [路径对照](../scripts/check_config_windows.py)核对。Node 24 的 win32.resolve 与 win32.dirname 对设备前缀的根界定不同。初版 7,944 组有 162 处差异，保留种子和原序列后追加 2,457 组，修正后全部一致。另以 672249、672250、672251 三个种子各检查 21,220 组含重复边界的扩展输入。
- 4,725 组字段用固定提交的 env-replace 与显式 Node win32 操作组合。原 3,696 组默认路径、307 组命令及 176 组环境导出继续通过。每驱动器环境变量的模拟由 [Lean 单测](../Tests/Config.lean)覆盖。没有在 Linux 上读写任何 Windows 路径，也未验证 Windows 原生安装。

### P2.6c 显示默认值与配置编辑

- 对照 workspaces/config/lib/definitions/definitions.js 的 progress、color、editor、shell，lib/utils/display.js 的输入结束、首帧及日志写入，lib/commands/config.js 的 edit。子进程仅用临时目录与 /bin/true、/bin/false。分别接入 PTY 或管道，保留控制字符、换行、退出码、输出流与磁盘结果。
- [默认检查](../scripts/check_config_terminals.py)新增 528 组终端检查和 180 组环境定义检查。初次各有 79 和 24 处差异。修正丢失终端信息、模板和有效值混用、首帧被文本格式化后均通过。CI 标记 506 组、CI 名称 548 组、执行终端 114 组和原有配置回归通过。计时器超出首帧的显示仍为开放目标。

### P2.6d 本地命令颜色

- 对照 lib/commands 下的 version、pkg、ls、run、explain、fund、diff、cache 等。第一轮 504 组有 60 组差异。第二组 208 个细节用例中 44 组出现差异，涉及 32 组缓存时间记录，部分同时有输出差异。修正后 [终端测试](../scripts/check_config_terminals.py) 1,420 组通过。所有命令都在隔离项目执行，脚本仅打印进程 COLOR，fund 无参数，未打开浏览器。
- 新增颜色用例显式设置 --no-progress，使写入与读取终端颜色独立于进度时钟。diff 在 .lake/build/terminal-diff-raw 保存原始流、状态、两行索引和时间区间。逐端核对 left、right 的精确缓存键，沿用 [normalize_cache](../scripts/check_fetch.py) 校验原校验和与毫秒时间范围，再对齐时间及依赖该时间的校验和。其余索引字节、内容和文件模式仍逐项比较。

### P2.6e 查询与预览终端

- 对照 lib/npm.js、lib/utils/display.js、lib/commands/{view,search,outdated,doctor,install,update,pack}.js 与相应的 test/lib/commands 测试。首次 [只读查询对照](../scripts/check_registry_colors.py) 有 24/260 组输出不同。改用各自的流后通过。仅允许本组临时服务端口，核对完整 GET 请求记录、退出码、原始双流和磁盘快照。
- 同文件 176 组预览和本地检查中，最初 32 组 pack 索引因毫秒时间戳而异。只接受 cwd 对应的唯一 tarball 键，索引校验与时间边界沿用上一节。安装和更新以 [checked_time](../scripts/check_install_cli.py) 核对唯一耗时行，PTY 换行必须可逐字节还原。原始流、退出码、原始索引和区间留在 .lake/build/terminal-preview-raw。另检查项目文件未变。连同环境和此前的终端专项共 1,856 组通过。其余命令共用颜色选择，未逐个新增终端场景。

### P2.6f 进度帧

- [check_spinner.py](../scripts/check_spinner.py) 在固定导出内读取 lib/utils/display.js，在同一词法作用域取出 Progress，传入可控时钟和定时器。保留原实现，逐步比对每次 tick、write、off、resume 后的字节和下一截止时刻。覆盖 3,718 组序列，其中 800 组带固定种子的交错事件。不会用真实进程的执行速度判定定时器边界。
- 构建、测试和证明清单通过。证明清单首次拒绝文件中以完整命名空间起首的定理位置，改在对应 namespace 内声明。另一个 Arborist 脚本策略快照完整回归在 check_writer 的原版 pacote 端超过 40 秒。原快照同一 1+65 项单测通过，保持原超时和全量回归入口重跑。

### P2.6g 进度调度和终端交接

- [check_progress.py](../scripts/check_progress.py) 对照 lib/utils/display.js、lib/cli/exit-handler.js、lib/commands/{init,config}.js 和 @npmcli/run-script/lib/run-script-pkg.js。28 组前台测试仅运行临时脚本，比较退出码、完整原始流、文件与模式。14 组延迟查询中 8 组启用进度，本地服务必须观察到至少四帧才回复，6 组验证禁用。初次调试发现 init --yes 缺少恢复、view missing 的多行诊断没有逐条重画，现已修复。
- 动态帧数取决于进程调度。保留 .lake/build/progress-raw 中的双流、退出码、读事件时间及临时服务放行位置。核查完整帧序、每帧清屏、重复和前进次数界限、各行及 JSON 前后的重画，再比较其余双流字节、文件及完整请求。精确边界另用 3,718 组确定性序列复核。联合复跑 1,856+42+114 组命令全部通过。
- p11apiArbIdealAdd 的 selection-9ez6v4r1/registry-262 首次出现原版 reify:save 在本地服务回包后、vnpm 在回包前的日志次序差异。原树 picker253A 的 483+72+6 项复跑通过，保留原始比较和整套复跑。另有一组 reify 验证和三项待调度任务随宿主进程结束，记录 143 并重新排队。

### P2.6h 受控查看器

- 对照 lib/utils/open-url.js、lib/commands/{help,docs,bugs,repo,fund,edit,explore,exec}.js。临时 PATH 仅含记录参数的查看器替身、sh 和固定 Node。第一批 132 项原始流有 53 项差异，涉及查看器恢复、help 非零退出时缺失命令、数字着色和时钟。查看器切换前允许延迟首帧，恢复时必从第一个显示字符开始。按实际调用记录、日志条数、标准输出、周期与总时长验证每段帧序和清屏。保留 .lake/build/viewer-raw 内原始流与计时，再比较其他字节、状态和完整目录。
- 最初假设只要参数中出现 --no-progress 就禁用进度。第 129 项原版实际启用了进度且调用查看器。对照 nopt 和独立 config get 确认 --no-browser 紧接长参数会消费该词。保留原顺序并新增反向顺序的 9 项，另对两个实现各断言 6 项开关值以及查看器调用。141 项连续复测四轮。Lean 测试第一次只设置终端，未加载颜色默认值，补全默认层并另外检查未设置颜色时的纯文本。

### 依赖配置的输入与失败路径

对应 `workspaces/config/lib/definitions/definitions.js` 的 `buildOmitList` 和 `workspaces/config/test/definitions/definitions.js` 的 `flatteners that populate flat.omit array`。固定快照上 560 组标量对照最初有 113 组差异。例如文件中的 `omit=true` 在清理类型之前就抛错，`omit[]=true` 则保留一个元素。only 和 also 经字符串转换，production 与 dev 按真值判断，optional 只接受布尔值。

`scripts/check_dependency_config.py` 隔离执行原版和 vnpm，560 组标量、144 组错误顺序、260 组数组转换与覆盖共 964 组的退出状态、两个输出流及文件快照相符。包含原始 JSON 错误和只打印三项环境变量的自有脚本。未用这些结果推断多层追加已经一致。

### P2.7b 跨来源的依赖配置

`workspaces/config/lib/index.js` 的 flat 遍历继承链，`buildOmitList` 先修改旧数组，再在当前对象上重绑定。初次 840 组中 192 组长列表和 58 组脚本输出不同。另增 648 组环境与别名组合、216 组全局配置到命令行五层配置，同时核对默认层和导出。共 2,668 组原始流、退出和文件树匹配。命令层的产物与配置快照独立，未改系统环境。

早期完整回归两次在原版的 `scripts/check_arborist_labels.py` 触发既有外层时长断言。labels-iuvqu55z/default-engine/registry-0 的两段和 132119437 ns、外层 127544896 ns。labels-j2owmr_v/registry-77 的两段和 58583370 ns、外层 58037347 ns。原树另一次复查 labels-be8fbwf5/preview/registry-22 也触发，和 139273362 ns、外层 136721484 ns。各自固定快照限制到四个逻辑核后，192 项、48 项预览及 6 项默认引擎、18 项拒绝全部保留并通过，完整回归另行复跑。

### P5 复杂的 Git 引用

对应 `test/lib/commands/view.js` 的 package from git、package with semver range 和随附 `@npmcli/git/lib/{lines-to-revs,clone}.js`。首次 54 项有 11 处差异。修正 pull 短名和同名 latest 后，根与子目录合计 98 组退出、原始流、文件树一致。[额外 10 组](../scripts/check_git_refs.py)覆盖同名分支、完整标签名及固定提交。原版把标签指向的提交写进 _resolved，实际清单却对应同名分支。两边分别以 Git 对象独立断言，未计为等价。临时仓库包括未提交的文件，执行前后完整快照相同。

同时复跑原有 144 组版本目录、129 组 CLI、9 组直接库调用、96 组本地库接口、3 组子模块和 4 组已知摘要。原版 CLI 临时目录残留仍单独核验，原有 12 个子目录差异及 4 个错误摘要、10 个拒绝也保留。

### Git 的换行属性

[Git 属性测试](../scripts/check_git_attributes.py)对应 `@npmcli/git/lib/clone.js` 检出和 `workspaces/libnpmpack/lib/index.js` 重新解析 _resolved。临时仓库用 Git 写入原始 blob，比较 checkout-index 和 Lean 的字节及容量。932 个样本覆盖 256 种单字节值、混合换行、二进制和转换阈值。48 组端到端检查有 24 组直接一致，另 24 组核对原版清理残留后完全一致。历史版本 12 组直接一致。初次将 `old::path:src` 认为只包子目录，原版实际丢掉了未固定的路径。保留对子文件的原始字节断言，另逐项检查根、子目录、完整归档路径和固定提交，未提交属性与 .git/info/attributes 均与提交冲突。

只在存在 .gitattributes 文件时使用系统 Git 的 `check-attr --source`。已验证 Git 2.43 的空临时裸库和所选对象路径。信任 Git 的属性匹配、属性宏与路径解析，不执行外部过滤器。当前采用 POSIX 原生 LF。check-attr 把字面字符串 text=unset 和 -text 都显示为 unset，二者存在歧义，已观察到前者与 eol=crlf 同用时 Git 会转换。后续需区分。

早期完整快照 p11apiArbReifySweep 在 `libnpmexec/test/registry.js` 运行 30100.068ms 触发原 30 秒超时，随后缺少两个分支。同一树重新执行 `python3 scripts/api_tap.py libnpmexec` 的 26 个文件通过，四列覆盖率均为 100%。超时、断言和覆盖率要求保留，另行复跑完整检查。

### Git ident 标记

`scripts/check_git_attributes.py` 以固定测试 blob 和 Git checkout-index 验证字节。第一轮 2,325 例中 45 处差异都关联 text=auto eol=crlf 的缓冲读取。增加流式失败后是否重新识别美元符号、标记内部空白、异常字节和截断的用例，10 种属性组合共 4,650 例均一致。20 组额外 CLI 中 10 组直接一致，另 10 组在核对原版临时克隆清理后完整一致。932 组换行字节和 60 组既有命令复查通过。

早期完整回归的 labels-_hdwqtsd/preview/default-engine/registry-0 原版两段计时之和 132033234 ns 超过外层 131933420 ns，原树四核复查 192、48、6、18 项通过。为释放临时盘空间转存编译库时，p11apiArbIdealAddB 和 p11apiArbIdealMissing 被 api_runtime 的普通目录检查拒绝。已逐份还原并复查，两树的原始 exec-lock 28 组直接、82 组独立和 6 组差异检查均通过。完整检查重新排队。没有更改超时、计时和部署检查。

### Git 属性值的类型

Git 的 `check-attr -z` 把真、假和同名字面量显示成相同的 set、unset。首轮 32 组 CLI 有 14 组不同。现在以受控空模板临时仓库取代上一步的 bare 和 `--source` 查询。仅在该临时目录写入经路径复查的普通 .gitattributes 文件。按原路径解析嵌套模式，复用已读的规则 blob，额外读取计入对象容量。在查询副本中仅将特定字符串的首字母改成大写，区分布尔值与未知值。其余匹配仍交给禁用全局、系统配置的 Git。无索引、源仓库本地覆盖、外部过滤器或包内容检出。

`scripts/check_git_attributes.py` 增加 52 组直接一致的打包与安装用例，覆盖同名文件、带引号和转义的模式、宏、注释、覆写、空白与二进制。既有 932、4,650 组字节差分和 80 组 CLI 通过。未将非法规则的诊断等价列为已验证。

### Git 工作树宽字符编码

`scripts/check_git_attributes.py` 比较 `git checkout-index` 产生的实际字节，23 种编码名、7 种规则组合和 34 组输入共 5,474 例。覆盖 Unicode 码点边界、原始标记、空内容、截断、错误序列及组合转换。Git 对空文件不附加标记。非 UTF-8 名称切换到缓冲检出，非法输入按整文件保留前两步结果。

每组用新的仓库和空工作树计算期望。首次试验在同一工作树反复更新索引，第二次受旧的属性规则影响，Git 对照未展开 ident。分离后按相同断言核对 7 次打包、7 次安装，每个 150 个文件。原始流、退出、完整树及源码快照均核对，保留清理前后的两次原版结果。复查一次原版残留 1 项。完整属性套件 11,056 组字节、146 组命令均通过。未验证所有 iconv 编码、无效编码诊断和大端宿主。

### Git 单字节与 UCS 检出

`scripts/check_git_attributes.py` 依据本机 Git 确定实际别名，保留 7 个未识别名称作对照。覆盖 0 到 255 的字符、27 个扩展符号、不可表示字符出现在有效前缀前后、损坏 UTF‑8、NUL、换行、标记。Latin‑9 与 Windows‑1252 的字节重分配分别核对。UCS‑2 遇补充平面字符保留整段原文，UCS‑4 省略字节序时按大端处理。4,398 组字节样本一致。扩展编码清单后再检查每个打包和安装结果中的全部 367 个文件，14 对均一致，其中原版一次直接退出残留 1 项。未覆盖其余字符集、本机 Git 以外的编码别名表和错误流。

### 包文件模式的花括号

将原有注册表范围解析提取至 `Vnpm/Data/Brace.lean`，保留原接口及 100,000 项、4,000,000 字符的上限。按字符和整数方向展开范围，保留前导零和正负步长的语义。文件模式先做花括号展开再按路径段匹配。超过预算的模式不产生匹配。尚未证明所有特殊转义或资源上限与外部解析器一致。

`scripts/check_pack_patterns.py` 比较上游 npm-packlist 和实际临时目录的 96 组文件列表及警告，另有 39 组 Git CLI，26 组直接、13 组独立核对原版残留后完整一致。复查原有 323 组目录、315 组注册表、96 组发布时间、10 组边界和 49 组 Git 打包。

### files 路径展开

`Vnpm/Archive/PackageGlob.lean` 区分 npm-packlist 预先展开的 files 规则和 ignore-walk 匹配。合并点段和连续递归段，按实际目录计算递归通配符后回退的候选。仅使用包内清单。末尾 ** 的直接命中文件取决于前一段是字面路径还是通配；目录匹配和只选目录规则另算。对照 globSync 在合成目录的输出，再用 npm-packlist 复查 80 个模式的包含和排除。Git 的 45 例中 30 例直接一致，15 例另核对原版残留后完整一致。整体复查 323、96、160 组目录和 39、45 组 Git。未跟随符号链接或到包外取文件。

### 扩展通配符

`Vnpm/Data/ExtGlob.lean` 复用字符类及 UTF‑16 单元，按后缀可接受位置反向计算。否定组检查后续模式，重复匹配只从未访问的位置继续。复现固定版 minimatch 对空分支、末尾没有字面文字的否定组及单独星号的处理。ignore-walk 另将目录的末尾斜杠视为空段检查，files 预展开保持自己的尾段规则。

`scripts/check_pack_patterns.py` 的 694 个模式和 385 个名称初测 57 个模式出现 2,176 处差异。另 9 个 .npmignore 用例受空段影响。修正后完整复查 267,190 次匹配、707 组目录与 135 组 Git 命令。其中扩展模式占 128 组目录和 51 组 Git，后者 34 组直接一致，17 组经独立核对原版清理后完整一致。未覆盖所有递归深度、错误分组恢复或 Unicode 大小写。

### 多语言文件名的归档与报告

完整回归中 `scripts/js/pack-live.cjs` 原快照及三次同树复测分别在写入 405、399、477、425 条目录记录时达到 180 秒。目录对照、前台双流、故障、缓存和保护断言保持不变。引入 `Lean.Data.Json` 使 vnpm-api 从前一版 19,855,400 字节增至 148,972,712 字节。改为 `Vnpm.Data.Json` 后当前开发树实测 20,142,736 字节，原入口两次 62.74、62.91 秒通过。此处相邻阶段的大小和当前开发树的耗时只作诊断，受并发负载和其他改动影响。一次附加命令将 contents 误交给 vnpm，退出 1，已按差分入口交给 dataProbe。

`Vnpm/Runtime/PackageOrder.lean` 通过既有 Node 路径使用内置 Intl.Collator 和 Unicode 大小写表，输入为标准输入中的字符串字段，环境隔离，无 npm 模块。可打印 ASCII 常用路径继续使用 Lean 实现。含其他字符或超过数字段长度阈值的清单使用 ICU。归档按小写扩展名、基名与完整路径。报告按首 UTF-16 单元分组、区分大小写且比较数字，权重相同保留原始 tar 顺序。打包、发布前检查和暂存下载共享报告处理。外部区域数据和排序权重是否正确属于信任假设，Lean 检查行数与边界，在保留的原对象上稳定排序。

首轮 Git 48 组 27 处不同，本次修正剩余 6 处。追加包含标点、控制字符、数字、重音、中文、日文、韩文、表情符号等样本，`scripts/check_pack_patterns.py` 新增 26 组目录和 78 组 Git 命令，52 组直接匹配、26 组另核对原版残留后匹配。复查 `scripts/check_contents.py` 的 471 组完整报告及 `scripts/check_writer.py` 的 76 组压缩字节。

### P2.8a 锁文件工作区

- [固定源差分](../scripts/check_workspace_patterns.py) 对照 `node_modules/minimatch/dist/commonjs/index.js` 的默认 match，以及 `@npmcli/map-workspaces/lib/index.js` 的 `appendNegatedPatterns` 和 `virtual`。直接比较 292 条规则 × 117 个原始路径、825 个有序结果或错误消息。含重复排除、同名包、无名作用域文件夹、空根键、空段、反斜线、隐藏名、多个字符集和损坏声明。
- 实测 `p/**` 不匹配锁键 `p`，但磁盘 `glob` 会返回目录 `p`。两域需分开处理。最初 262 条规则中四条在整段备选 `*` 上允许了空串，扩至 292 条后另有五条可选组后缀的隐藏名差异。修正后全量重建 dataProbe 再跑两矩阵均一致。未穷尽嵌套可空组和所有 Unicode 类。

### P2.8b 目录匹配顺序

[磁盘对照](../scripts/check_workspace_patterns.py) 调用固定版 `mapWorkspaces`，在同一临时根比较 540 份有序成员列表或完整错误消息。包含父包、重复包名、无名作用域包、普通文件、空目录与隐藏分支。再运行 24 份声明各三条 `pkg get name --workspaces`、`prefix` 和 `root`，对比输出流、退出状态及目录快照。全部一致。候选目录先按英文顺序，再按 `minimatch` 的 partial 匹配分组。例如先声明 `p/a/j` 再声明 `p/*`，会先输出后者也选中的 `p/a`。显式根 `.` 与通配双星行为不同。

### P2.8c 英文工作区排序

- [混排用例](../scripts/check_workspace_patterns.py) 对照 `map-workspaces` 的 `matches.sort`，包括大小写、标点、拉丁扩展、组合字符、非拉丁字母、汉字、表情、同名冲突。实际比较有序键值对和错误中的全路径顺序，随后运行 27 条 `pkg get` 与 `prefix`。全部一致。
- 默认以 Node 的 `Intl.Collator('en')` 为非 ASCII 字符串的区域排序基础。重跑共享打包接口，52 个 Git 样例直接一致，另 26 个在上游清理临时克隆后复比一致。

### P2.8d 显式 workspace

对照 `lib/base-cmd.js#setWorkspaces` 与 `lib/utils/get-workspaces.js`。[筛选矩阵](../scripts/check_workspace_patterns.py) 使用 6 个工作目录 × 94 组过滤器 × 两个根包开关。检查包名与相对路径、开头的感叹号、扩展分组、数字区间、绝对目录、空串、无匹配及根与子包同名，按键顺序和完整报错比较。在 178 个 CLI 对照中 150 次读取、14 次设置、14 次删除，比较完整文件内容、模式和输出。此前 98 处差异修正后均一致。

### P2.8e 工作区读取失败

[命令对照](../scripts/check_workspace_errors.py) 比较 `workspaces/config/lib/index.js` 的提前失败、`@npmcli/package-json/lib/normalize.js` 的内容检查与 `lib/commands/pkg.js` 的显式工作区。即使筛选器只选中第一个包，也要先检查其余候选清单。目录 ERRNO -21 在配置加载期间仍以 235 退出。仅声明不是数组时使用 EWORKSPACESCONFIG，空条目等类型错误无该码。374 个 CLI、139 个普通初始化、50 个工作区初始化全部一致。配置项目、Arborist 工作区映射、磁盘、虚拟边和虚拟树共 9,540 个直接比较、43 个独立约束通过。

早期 P11 理想树添加批次的完整回归再次停在 `check_arborist_fix.Repair.validate`。`labels-sxs41lya/registry-99/js` 原版计时 audit 111,552,998 ns、reify 20,023,579 ns，合计超过外层 128,942,488 ns。保留失败和断言。同一快照在四个逻辑核执行 `check_arborist_labels.check_labels(npm)`，192 组、48 组预览、6 组默认 VM 与 18 组拒绝用例通过，完整套件另重排。

### P2.8f 原始键与合并结果

[类型与显示](../scripts/check_workspace_errors.py) 保留前批 374 例，另有 242 份异常名称和根包测试。616 例初次 139 处差异，经 P2.8e 剩余 35 处，现全部一致。再用 18 对近似名称 × 3 种根名称 × 11 个筛选组合 × 两种根开关，比较 `get-workspaces.js` 的原始 Map 键值对，1,188 组匹配。另 432 个命令对照 `lib/commands/pkg.js` 与 `lib/utils/display.js` 的外层合并。重复数组、对象按不同清单保留，数字和文本键不混同。缺少根名称时，根对象和带键的子对象合成同一输出。

### P2.8g 工作区目录链接

使用 `glob/dist/commonjs/processor.js` 的 testGlobstar 和 `pattern.js` 的 checkFollowGlobstar 作参照。[242 组目录与 95 组进程](../scripts/check_workspace_patterns.py) 只在临时树内建链接，含断链、普通文件链接、自引用、两条路径引用相同目标、开头与内层双星。原样比较逻辑路径、同名错误、`pkg` 输出、退出码、链接和写入结果。初次 104 处差异已消除。

### P11.13e 迁移安装回归与第二次冒烟复查

- 固定提交 7acc37758c66 的根套件由 `python3 scripts/upstream.py test` 执行，通过 129 个文件，原测按平台跳过 8 个子项，根覆盖率四项均为 100%。`python3 scripts/upstream.py --fixture-registry workspace config libnpmaccess libnpmdiff libnpmexec libnpmfund libnpmorg libnpmpack libnpmpublish libnpmsearch libnpmteam libnpmversion docs mock-globals mock-registry arborist` 另通过 104 个文件。保留各自覆盖率要求和警告，mock-globals 报告语句 97.45%、分支 89.04%、函数 97.14%、行 97.05%。这些只计原版。
- P2.8g 后的 Linux x64 分发包 SHA-256 为 `f5084da67df0e03214660edf84682fb11d9de899c23296533f5cbdde4cb05ca7`，114,313,730 字节，1,240 个有效负载文件。[安装测试](../scripts/check_release.py) 独立重建两次并逐字节比较。npm 和 vnpm 各自安装一次到全局和项目，移动目录再从新地址启动。每个安装与开发版各跑 [13 步](../scripts/check_release_projects.py)，共 65 组。每步比较退出或信号、两个输出流、全部文件内容、文件权限和链接目标。仅对 pacote 索引按既有规则验证时间区间、原始摘要后替换时间及对应摘要，保留原始行、命令、输出及 tgz 到 `.lake/build/release-raw/workspace-*`。关联 `test/lib/commands/{pkg,ci,ls,query,pack}.js`、`smoke-tests/test/{install-links-package-lock-only,pack-json-output,npm-replace-global}.js`。默认差分含开发和迁移两处入口。
- `check_matrix.py` 复核 135 条路径和别名、77 个命令文件，`check_workspace_api.py` 复核 12 个包的 462 个描述符、12 个故意变更及既有 260 个描述符。`check_native.py` 复核 7 个 C 文件的 17 项签名。生成文档搜索 9 例和查看 20 例均一致。
- `python3 scripts/smoke.py --fixture-registry` 分别传入 original、development、packed，原封不动的七个测试文件均有报告，各通过六个并退出 1。失败的 `large-install.js` 在有锁路径缺 `zod-to-json-schema@3.21.4` 的归档，无锁路径缺 `@emotion/react` 的元数据。离线本地服务记录 1,392、129、129 个 GET，请求量不同。原始输出分开保留。1,178 个目标地址中只有 109 个在 Arborist 的测试数据中找到匹配归档。并未通过该冒烟测试。

### P11.13f 嵌套图安装与缓存时序

- `workspaces/arborist/lib/arborist/reify.js` 的 `_unpackNewModules` 先发起整批请求，再等待结果。`node_modules/pacote/lib/fetcher.js` 的 `tarballStream` 可按已有摘要读取缓存。原有 vnpm 的 CLI 在逐次解包时再判断命中，大图 52 个共享桶各只写了一行。现复用 [Unpack.batch](../Vnpm/Runtime/Unpack.lean) 探测，并在真正读取时继续检查路径和数据。实现只固定批次内的先后关系，没有模拟实际并发调度。
- 从 `smoke-tests/test/fixtures/large-install` 的固定 Git 对象构造独立的 [file 测试](../scripts/check_nested_install.py)。保留嵌套位置、版本、别名、平台、开发及可选标记和依赖声明。为 1,178 个地址分别生成清单和无副作用的 bin 内容，改用相应的本地地址和新摘要。原 `@emotion/react` 的 `11.10.` 是需查询注册表的标签，锁定版本为 `11.11.1`。仅在这套派生输入的两个根声明中明确使用锁定版本。原始冒烟文件、断言和 `benchmark.large_install` 的原输入不变。原标签加本地包的探测中，install 和 ci 均报 ENOTCACHED，vnpm 缺原版的 ERESOLVE 说明，尚待处理。
- `check_nested_install` 比较完整快照、索引每一行、输出及退出状态，时间按既有规则先检查后归一化。独立核对每个包的名称与版本、隐藏锁位置、每个摘要的写入次数、已安装包的弃用提示。10 组中完整、去开发、去可选、两者都去分别安装 1,264、242、1,260、241 个包。另复测本地解包 181 组、8 组已知失败行为、可写安装 286 组、预览 253 组及原有性能用例，全部通过。

### P6 / P11.13g peer 覆盖警告

- [check_peer_reports.py](../scripts/check_peer_reports.py) 关联 `workspaces/arborist/test/place-dep.js`、`workspaces/arborist/test/arborist/build-ideal-tree.js`、`test/lib/utils/{display,explain-dep,explain-eresolve}.js`。固定输入的 114 个安装、更新、移除和 ci 命令在两端分别启动，核对 439 次覆盖警告、退出状态、完整输出、项目和缓存。原始流与索引保存在 `.lake/build/peer-raw/reports-*`。
- P11.13f 派生的大图仍用本地归档，在这里保留 `11.10.` 标签，七种调用包括 legacy、strict、force 和低日志级别。最初 install 在两端 stderr 分别为 5,578 与 233 字节，求解器已有完整的九个事件。现在默认 install、ci 的 5,578 字节均完全匹配，退出 1 并报告 ENOTCACHED。
- 探测本地包升级时，把 `ci` 版本不匹配场景交给 check_reify.pair 会在原版触发 `ci cleaned before validation`。进一步检查发现，10 个场景都只在缓存中读取并写入新归档。保留 pair 和原套件的全树不变断言。本批用独立观察器逐个验证新增的 12 个路径、CACHEDIR.TAG、摘要、归档、索引和项目未变，未额外允许其他写入。首次独立检查漏列 CACHEDIR.TAG，现明确验证其权限与内容。

### P6 / P11.13h ERESOLVE

- [check_peer_errors.py](../scripts/check_peer_errors.py) 对应 `workspaces/arborist/lib/{place-dep,arborist/build-ideal-tree}.js`、`test/lib/utils/{explain-eresolve,error-message}.js`。73 组本地包覆盖不同依赖类型、严格模式、日志位置与写入错误。44 组回环测试逐一核对 268 个请求的顺序、方法、路径、请求头和正文。13 个已有 peer 来源时终端列两个并按字符长度缩短余项，文件列出完整来源。检查两种失败摘要及仅在放置失败时出现的冲突候选。
- 原始流、退出码、参数、文件和索引记录在 `.lake/build/peer-raw/errors-*`。仅在指定目录和文件名格式中替换通过起止时刻验证的同一 UTC 标识。七组开启调试的用例单列 `debug.diff`。npm 的 35 组事件与 vnpm 的 24 组中，共有事件按序逐字节一致，含错误正文和报告路径。其余 11 组是原版缓存信息、取元数据记录、JavaScript 调用栈和未完成的计时，单测分别检查形状及计时范围。两端完整调试日志仍不同。
- 重跑 108 个日志 CLI、5 组清理、4 组 ci、10 组保护性检查、32 个并发写入者，并复测 P11.13g 的 114 组警告、2,019 组放置、1,084 棵目标树、262 组求解。独立 Lean 测试核对不可用目录、链接目录、报告重名、标识无效和颜色处理。

### P6 / P11.13i 清单预取上限

- `workspaces/arborist/lib/arborist/build-ideal-tree.js` 用 `promise-call-limit` 处理放置后发现的问题边。原来整个批次共用最早的缓存快照，七个声明使用两个 CPU 时多发六次请求。首轮 30 组里有 25 组请求差异。[check_prefetch.py](../scripts/check_prefetch.py) 按可用核心设置子进程亲和性，附加必需和可选依赖缺失用例。默认监听队列在 16 核两组中引起连接重试乱序，扩大本地模拟服务的监听队列后连续三轮 42 组、每轮 709 个请求逐项一致，原始计数、流、锁文件与顺序留在 `.lake/build/solve-raw/prefetch-*`。
- 受控回环注册表提供 P11.13f 的合成包和 1,065 份元数据，并在合成数据中把原标签映射到锁定版本。无锁 `install --package-lock-only` 的 2、16、32、96 核首轮分别匹配 1,073、1,132、1,157、1,175 个请求。8 核原版首轮 1,107 次、vnpm 1,105 次。重复运行原版得到 1,105 或 1,106 次，32 核也出现总数相同但重复条目不同。原始记录保存在 `.lake/build/peer-raw/largeReg{A,B,C,D}`。单端复测脚本第一次仍按双端结果索引而退出，修复脚本后完整重跑九次。保留不一致记录，不把这些并发结果算作逐项全通过。
- 复跑 295 组安装、258 步缓存、106 组传输、2,019 组放置、1,084 棵目标树、262 组求解及各自边界测试。另一次目录创建阶段的完整差分在上游 `audit-fix-nvsiv7um/registry-238/js` 失败，计时 99,533,473 加 15,063,614 大于 111,445,939 纳秒。保留断言，在同一快照以四核重跑 `check_arborist_fix.check_fix` 的 334 组、默认引擎 7 组、21 个开关与 12 个并发编辑，均通过。完整差分另排。

### P7 / P11.13j 嵌套归档次序

- 上游 `workspaces/arborist/lib/arborist/reify.js` 在载入树之前已检查根 node_modules。普通嵌套目录在 `#extractOrLink` 等待目录检查，强制模式省略这项等待。[check_install_order.py](../scripts/check_install_order.py) 含 1 至 5 层的多分支、带作用域名、install、ci、强制选项，用单个连接位置和单线程文件队列比较原始请求。最初 40 组中 28 组次序不同。修复后扩充到 48 组，完整请求、输出、锁文件与安装结果均一致。
- 复跑 295 组注册表安装、379 组离线 linked 与 118 组回环 linked、302 组本地内嵌包与 50 组回环、164 组补丁、261 组全局与 72 组回环全局、10 组千包本地归档、286 组可写安装、1,536 组地址选择及对应独立边界测试。千包回环注册表的普通与单连接两种配置分别执行有锁、无锁安装，四组的请求次序、输出和文件快照一致。
- 另一次旧锁清单补全阶段的回归中，`audit-fix-o6em3lm_/registry-76/js` 计时 51,981,889 加 21,824,174 大于 73,049,868 纳秒，触发原有断言。保留原记录和条件，在同一快照的四核环境复测 `check_arborist_fix.check_fix` 的 334 加 7、21、12 组检查通过，完整差分另排。

### P11.13k 大图回环安装

- [check_nested_registry.py](../scripts/check_nested_registry.py) 由固定提交 `smoke-tests/test/fixtures/large-install` 的锁文件结合 P11.13f 合成包生成注册表。原始项目清单直接按字节使用，标签 `11.10.` 在模拟元数据中指向锁定的 `11.11.1`。两端仅能访问同一回环端口。日志、缓存、前缀、HOME、项目目录隔离，禁用脚本，模拟服务仅接受 GET。保留原始 `smoke-tests/test/large-install.js` 及其真实依赖缺失记录。
- 两端各取相同的前两个可用 CPU，固定清单队列为单槽，避免异步完成次序改变重复请求。文件池大小为一。四对 CLI 逐项比较 HTTP 请求、完整文件状态、退出值和输出，文本的耗时字段按已有边界检查，保留未变更的原始流。归档读取与元数据读取均有独立计数。每组实际请求 1,136 个不同地址的 1,264 份归档，52 个地址重复。无锁额外请求 1,065 份文档，另有 node-notifier 六次和 canvas 两次返回 404。未改变原注册表测试的模拟内容或断言。原始数据在 `.lake/build/install_registry-raw/nested-*`。
- 单独记录子进程创建，有锁与无锁安装分别启动 1,264 和 2,337 次 curl。该次带进程跟踪的耗时不作性能基准。

### P5 / P11.13l 进程内 HTTP 读取

- 对应 `node_modules/pacote/lib/registry.js` 的 packument 与 `remote.js` 的 tarball。入口仍经缓存、请求准备、重试和跳转处理。[测试探针](../Tests/FetchProbe.lean)直接调用读取器，缺少 libcurl 时报错。[隔离对照](../scripts/check_package_read.py)分别使用系统 curl 和读取器，核对发到回环服务器的 GET、路径、请求头、空请求体，以及状态、原因、响应头、二进制内容与解压错误。覆盖 0 至 1,048,577 字节、16 KiB 两侧、gzip、deflate、204、302、304、404、429 和 503。另对正文提前结束核对 curl 的非零状态、两次 vnpm 独立调用各一次请求、错误和空缓存。三组不符合条件的输入均未发请求。
- 复查 295 个注册表安装、258 个缓存步骤、106 段写入请求、38 组代理和 15 组 TLS。42 组清单预取、48 组解包、10 组本地大图和四组回环大图通过。另跑 linked、内嵌包、补丁、全局和可写安装、放置与求解、Arborist 日志和计时。用进程跟踪分别确认有锁、无锁的 JSON 用例由 1,264、2,337 次 curl 启动降至零，无改动请求顺序和两份锁文件。此次仅为模拟 HTTP 服务测量。

### P11.13m 回环安装基准

- 2026-12-23 的[三方基准](../scripts/benchmark_registry.py)共保存 60 组退出值、原始输出、请求、锁文件和资源读数。预热与每轮均核对完整项目，计入统计的每个实现合计 32,409 个请求。单独复跑 P11.13k 的默认四对 CLI。
- 无锁分析的第一次独立 CPU 采样发现 perf 调整 PATH 导致 vnpm 探测的 Node 为 18.15.0，且采样缓存写入临时 HOME。差分报告请求头和项目差异。保留原断言与失败结果，单独的性能诊断显式还原测试 PATH、禁用 perf 的 build-id 缓存后，原样本 2,337 个请求与文件全部匹配。所有带采样的试运行均独立于表中未采样的计时。

### P4 / P6 / P11.13n 声明复用

- 对应 `workspaces/arborist/test/node.js`、`edge.js` 与 `arborist/build-ideal-tree.js` 的依赖来源、旧式 peer 选项和重新放置。改变清单字段顺序、包版本约束、accept、作用域、链接或工作区时，比较无历史记录、可用记录、错误记录与重新收集的结果。另验在当前位置覆写的依赖不能改变原始声明，移除节点后索引不留旧条目。
- 1,080 组声明、2,876 组有效性、224 组关系树、524 组标记、294 组虚拟图、2,642 组放置判断、2,019 组实际放置、1,084 组目标树、262 组实际求解、7,202 个大图请求对照通过。另跑覆盖规则、磁盘和工作区输入、扩展、补丁、锁及安装差异检查，原有旧版锁、工作区等单列差异继续独立断言。

### P4 / P6 / P11.13o 祖先顺序

- 对照 `workspaces/arborist/test/node.js`、`edge.js` 中的上级解析与覆盖关系。[显式插入缺失节点的组合测试](../Tests/Graph.lean)对三个搜索位置独立选择缺少项、指向已移除位置或命中两个现存节点之一。核对原候选列表、图索引和求解器结果，也检查请求来源不存在。
- 同 P11.13n 复查声明、依赖约束、图与选项、工作区、放置、求解和 7,202 个有序回环请求，既有单列差异继续独立断言。

### P4 / P6 / P11.13p 逐项插入

- 对照 `workspaces/arborist/test/place-dep.js`、`edge.js`、`node.js` 与 `arborist/build-ideal-tree.js`。[增量测试](../Tests/Append.lean)按不同次序放入循环请求、重名、大小写不同、peer、optional、作用域和嵌套包。直接调用增量分支、正式求解器与完整重建三方逐步比对节点全字段、位置、顺序、出入边和标记。九类非目标输入必须回退。另查补全缺失父节点、无效依赖的行为。
- 对会改写节点、出边、锁元数据和顺序的代码及测试夹具，显式丢弃不再适用的证明，不变更原有的陈旧状态测试。复查声明、放置、目标树、磁盘、覆盖规则、262 组求解、四对回环和十对本地大图、42 组预取、48 组嵌套解包、295 组注册表安装。

### P4 / P6 / P11.13q 请求来源

- [连续插入测试](../Tests/Append.lean)逐步从出边重算每个包名的请求来源，另查无请求的名称、重复的声明及陈旧的遍历顺序。回归 P11.13p 的图与安装用例，四对大图的 7,202 个请求、输出与最终安装全部匹配。
- 另在加入来源索引前重跑 P11.13m 的九轮基准并核对 60 条记录，结果见[性能记录](PERFORMANCE.md)。

### P4 / P6 / P11.13r 入边与遮蔽

- [追加测试](../Tests/Append.lean)按 `workspaces/arborist/test/{edge,node,place-dep}.js` 和 `arborist/build-ideal-tree.js` 检查实际树、直接插入与完整重建。初版新增夹具希望 `x` 和 `X` 产生两条边，清单解析实际按小写键保留后者。补充断言此结果，并向图显式传入两个声明，保留两条边、重复来源四条边和先后次序的检查。覆盖最后一条入边转移后的空项删除、别名安装和非标准槽名的回退。
- 复跑 P11.13p 的图与安装用例。第一次在 `scripts/check_prefetch.py` 的 `2-6` 上停止，6 核、单个 libuv 工作线程、依赖次序 `xxyyxxxyyzzzzz`，npm 预取 `z` 四次，vnpm 五次。原始输出保存在本机 `.lake/build/solve-raw/prefetch-hiqjigyk/2-6`。用同一脚本的 graph、响应、参数和独立初始目录重复 48 组，每组两次 npm 和一次 vnpm，8 组两次 npm 自身请求数不同。96 次 npm 中 88 次为五次，8 次为四次，vnpm 全部为五次。每组退出值、输出和文件一致。保留原请求断言，调度差异仍开放。
- 整轮复跑通过。包括 262 组求解、4 对模拟大图及 7,202 个请求、10 对归档大图、42 对预取及 709 个请求、48 对嵌套解包和 295 组安装。

### P6 / P11.13s 求解队列

- 对照 `workspaces/arborist/lib/arborist/build-ideal-tree.js` 的逐次出队和链接补入。[队列回归](../Tests/Ideal.lean)保留初始排序断言，再用跨 343 组三元输入的共享缓存比对原始比较函数，核对同一路径因父节点消失而变为顶层，以及非 ASCII 路径移动、重复项、跳过位置和多次出队。
- 构建、单测、证明清单及 P11.13r 的图和安装专项回归通过。复查两组入边与一组队列排序的九轮基准原始结果，包括预热、计数、执行顺序与资源记录，见[性能记录](PERFORMANCE.md)。

### P11.13t 私有扩展包

- [构建](../scripts/package_release.py)和[安装验证](../scripts/check_release.py)均支持 `--with-workspaces`。扩展包保留 CLI 与现有帮助、手册和依赖，增加 `workspaces/`、`bin/vnpm-api`、`bin/vnpm-arborist` 及五套固定的运行依赖。仅替换标明布局的 `runtime-root.cjs`，其余适配器按原始文件复制。根 JS 入口的删除提示保持。默认差分依次跑两种归档。
- 2026-12-23 Linux x64，标准包 1,240 个载荷、114,409,230 字节，SHA-256 为 `8d8814c401ae2ca1f1e494b9933c92f33c0a23ccb141dd3987e1427d447bd26e`。扩展包 2,440 个载荷、191,039,282 字节，SHA-256 为 `ee4b061df6bcf70f1f33b54063b63410c5d51678068cc4ebd67b77004d4e5fc4`。开发依赖仅用于制作和测试。每档两次构建逐字节一致，独立生成的分发文件复核摘要相同。
- 复跑上游导出和二进制接口对照。两档均用固定 npm 与 vnpm 在全局和项目路径完成安装、迁移、原位重装或 ci、移除。每档 6 对变更、204 项启动器、52 步项目验证。扩展版另在[使用方](../scripts/js/installed-workspaces.cjs)分别按子路径加载全部工作区。对照实际树和双向边、资助信息、配置来源、版本文件、原始归档字节与文本差异。八轮每轮 462 项导出描述，[诊断命令](../scripts/check_release_api.py)用原有 PID 和计时核验器比较 72 对帮助、版本、真实树、锁文件树与错误。
- 初次加入模块来源断言时，测试传入项目作为 npmPath，使配置读取项目清单。已分别传入真实安装根和固定导出根，并检查自身版本。除测试脚本外，安装侧已加载的 CommonJS 文件均须位于安装根内。完整两档复跑通过。另从 README 提取示例，在空的临时项目中安装扩展归档并实际加载，安装树有 23 项。没有对外发布。

### 后台快照复验

- `p11apiArbReifyMkdirB` 的 `repair-errors-p4rdrvsy/registry-174` 中，上游链接节点的计时结束晚于归档 GET 日志，vnpm 顺序相反。保留请求、文件、输出与日志次序断言。对同一快照分配 CPU 64–71 复跑，`repair-errors-4o7xi0ms/registry-174` 两边均先出现计时结束。224 组主例、两类各 24 组额外对照和 27 组必需脚本失败检查通过。另排完整复测。
- `p11apiArbIdealDamagedB` 的 `labels-2v38vkwl/registry-135/js` 中，原版两个阶段分别用 96,006,427 和 29,643,330 ns，总和比外层 123,375,508 ns 多 2,274,249 ns。保留计时约束。同一快照在 CPU 54–57 上复跑 `labels-r65ar7kn`，192 组主例、48 组预览、6 组默认运行和 18 组替换失败检查通过，另排完整复测。

### P2.9a 大整数权限掩码

- 参考 `workspaces/config/lib/{umask,parse-field,index}.js` 和 `test/lib/commands/config.js`。命令行文本先过语法判断，环境或文件里的数字字段在清理配置层时还会验证范围。单个 `0` 缺少八进制数字，`00` 可用。语法通过后，保留大整数的全部低位会导致读取、序列化和警告与 JavaScript 有别。溢出的非有限数在无效配置警告里按 JSON 显示为 `null`。
- 初次 154 组探查有 43 处差异，包括 42 处数值处理和一处 `config set umask=00\u2003` 的首尾空白。调整精度后仍发现 4 处文件或环境的警告差异，现已修正。扩展 [mask_cases](../scripts/check_config.py) 161 组，合计 369 组，加上原数字和校验共 812 组对照通过。原始空白输入留在写入专项复测。

### P2.9b config set 参数

- `lib/commands/config.js` 的 `keyValues` 只消费第一个等号，独立值即使含等号也只作为值使用。`String.trim` 作用于对象赋值之前。初次 218 组里 169 组有差异，包括 `umask=00\u2003`。切换到 ECMAScript 空白谓词后 218 组全部通过。其余 67 次普通写、2,015 次类型化写、353 次读、191 次校验和 154 次原始掩码探查也通过。
- [Tests/Edit.lean](../Tests/Edit.lean) 逐字检查 U+200B、U+180E、U+0085、内嵌空白、重复键顺序、无值与覆盖删除。新增测试最初用字符串检查解码后的 `all=true`，复现后分别验证解码为布尔值、写回字节及尚未保存的字符串赋值。

### P2.9c 配置赋值与对象枚举

- 参考 `lib/commands/config.js` 的 `keyValues` 及 V8 `JSON.parse`、`JSON.stringify`。直接构造 JSON 文本，避免 Python 字典在输入时提前合并。16 类键三重组合，加上转义文本同名与 5 个大小边界，新增 4,103 组。最长一组有 16,384 个键值对，覆盖最后值为 `null`、数字下标上限、前导零、组合音标及重复键。
- [check_data.py](../scripts/check_data.py) 逐一核对紧凑和两空格缩进输出字符串。11,857 组 JSON、102 组错误、2,998 组配置比较通过。Lean 另外检查每组的缺失键与原始列表倒序查找。

### P2.9d 两个编辑入口的空白处理

- 对照 `lib/commands/config.js` 和 `lib/commands/edit.js` 的 `split(/\s+/)`。初次 240 组出现 138 组参数差异，包括垂直制表符、换页及多种 Unicode 空白。调整后 240 组通过，另加 108 组直接分隔程序名、引号与反斜线的对照。
- 测试在临时目录创建可执行文件，将各参数用 NUL 隔开写入临时 HOME。分别返回 0 和 5 以核对成功及失败路径。348 组通过，另对照原编辑器 13 组、去空白写入 218 组、explore 和 edit 647 组及原 6 项路径保护。

### P2.9e 配置显示、模板和分层错误

- `lib/commands/config.js` 的 `list`、`listJson` 与 `edit`。初次 176 组里有 112 组差异。文本键和完整 INI 行按英文比较，JSON 以数组下标优先，`publishConfig` 按原次序触发未知键告警。前两项与告警补齐后还有 6 个空后缀显示为完整键。参照 `workspaces/config/lib/index.js` 的 `checkUnknown`，环境与清单保留空后缀，普通文件诊断仍回退完整键。又加入 114 组，发现彩色环境告警缺失和两个编辑器误写。
- `workspaces/config/lib/definitions/{definitions,index}.js`。触发用户代理模板的三个键为 `user-agent`、`workspace`、`workspaces`。早期 336 组探查有 216 处差异，混合依赖字段和跨层的另 106 组有 60 处。文本、布尔、空值、数组和节对象按实际输入区分，读取各层的顺序和层内先后决定首错。写操作同样比较退出后文件的有无、字节和权限。
- [check_config.py](../scripts/check_config.py) 排序 290、模板 442、读取 353、写入 67、校验 191、编辑 13、编辑参数 348、空白赋值 218，共 1,922 组。另过 2,668 组分层依赖配置和工作区告警 418 次直接调用、10 项边界检查。上述是本地隔离对照。

### P11.14a 命令选项进程对照

- [check_options](../scripts/check_options.py) 已按命令测试 CLI 解析。[check_matrix](../scripts/check_matrix.py) 另在每处长选项引用对应的命令上执行一次。每处引用有唯一的路径和定义标识。使用显式值，保留原版及候选全部参数。沿用矩阵测试的临时项目、固定的受控脚本、离线注册表、无真实账号、禁止外部连接及禁止真实发布的约束。SBOM 文档成功时照旧记录原始输出、核对 UUID 和时间后仅归一这两个字段。非零结果直接比较。工作区参数在无工作区的项目里验证失败行为。
- 初测 555 对有一处 `cache ls --cache=./cmd-cache` 未创建目录。参考 `lib/npm.js`、`lib/commands/cache.js` 与 `node_modules/cacache/lib/entry-index.js` 的 `readdirOrEmpty`。118 组启动探查有 60 组漏建目录，2 组 ENOTDIR 意外退出。新增路径含普通文件的分桶和配置文件选择路径，最终 [150 组](../scripts/check_cli.py) 通过。仅列表将不存在的父目录与普通文件视作空索引，其他异常和符号链接拒绝保留。目录创建失败的详细日志仍待复核。
- 两次运行 135 + 555 对，第二次只读复核文档。另通过缓存列表 81 组、模板 442 组、日志 108 组以及 5 组清理、4 组 ci 错误、10 组保护与 32 个并发写入。

### P11.14b 命令行工作区选项

- [check_matrix](../scripts/check_matrix.py) 保留无工作区的全部样例，另按固定提交的命令定义提取所有工作区引用。临时项目包含根包、两个子包、相对的安装链接和版本 3 锁文件，子包脚本只输出固定文字。每组用全新项目，按同样条件比较两个进程的退出码、输出、文件和回环请求。
- 另测 95 组中的 3 组 `diff` 在子包相对路径 `./other` 缺失时得到 254，1 组 `explain` 查询未安装对象得到 1。保留这些输入，再增加 4 组成功路径。两轮 135 + 555 + 95 + 4 组通过，第二轮只读核对生成表。

### P11.14c 选项与环境

- [check_matrix](../scripts/check_matrix.py) 的额外 22 组严格对应 555 处原测中非工作区的非零项。使用临时全局前缀、已安装对象、相对引用、局部脚本策略、假编辑器、关闭全局链接开关等条件，首轮结果保留。单独列出待审对象时 deny-scripts 返回 EUSAGE，ci 和 install-ci-test 的全局模式返回 ECIGLOBAL。合法全局 install、install-test、update 和 rebuild 接受指定的测试策略，忽略依赖脚本。
- 首次增加成功 ping 时两边耗时分别为 18 和 8 毫秒。仅成功的新增 ping 使用 [专用检查](../scripts/check_ping.py)，留存原始两流与进程计时，强制 JSON 与 PONG 各一次且相等、处于实际时间窗内，逐字节比较余下输出。另 93 组 ping 正常对照和既有的离线差异复验通过。
- 135 + 555 + 95 + 4 + 22 对实测两轮通过，同一输入另测 16 次缓存检索。首步必须恰好一次请求、返回非空数组，离线阶段不得有请求且流和文件保持原状。比较各客户端在相同回环地址上的结果，沿用已有缓存时间字段的严格核对。命令成功只记录该场景的结果。
- 脚本数组读取修复后 iniPolicyD 额外通过脚本身份 354 组、策略 480 组、事件 1,440 组、依赖脚本 1,008 和 180 组、链接依赖 750 和 225 组、重复安装 76 步、链接快照 16 组、链接生命周期 787 和 96 组、隐式更新 280 和 54 组、补丁脚本 262 组，保留原有 7、58、12 组回滚差异的独立断言。

### P2.9f 目录失败及日志记录

- 对照 `lib/npm.js` 的两个 mkdir、`lib/utils/log-file.js` 的打开与清理、计时文件输出。traceBadA 初测 48 组有 33 组不一致。[目录处理](../Vnpm/Runtime/Trace.lean)保留 `mkdir`、`open`、`scandir` 的不同错误位置，不再因预先递归创建父目录而把 ENOTDIR 混成 EEXIST。非目录和符号链接均不进入删除分支。保留已禁用日志时的清理语义和日志独占创建。
- traceBadD 的 72 组目录冲突包含普通文件、两种父路径深度、单独的日志目录、负数和零日志上限、定时、静默与彩色终端。沿用既有时间戳和毫秒检查，保留原始流、状态、文件和命令。54 组完整比较。其余 18 组仅 npm 含 Node 的 readdir 及 #cleanLogs 两个真实调用点，核对内部文件、行列结构、固定上游文件路径和源码位置，要求原生侧没有 JS 帧，其余内容含 ANSI、错误对象、状态和文件逐字节匹配。另通过 108 组原始对照、5 组异步清理、4 组 ci 诊断、10 项保护及 32 个并发写入。
- 同一临时目录的 prefixInstallD 核对 307 组前缀、67 组开发版、180 组环境、528 组终端、504 和 208 组颜色、2,668 组依赖配置。p2configDestination 的旧构建也复现 P2.4c 第 208 项，p2registryColors 复现 P2.6a 的 40 处安装根差异。旧结果保留，后续完整测试使用修复后的输入。

### P11.14d 保存锁文件时的物理状态

- p5gitAttrs 首轮在 `arb-lock-save-ow214kcv` 的父目录链接用例中，递归 readdir 跟随 `node_modules -> .`，测试快照重复记录相同文件，最终 lstat 返回 ELOOP，遮住被测调用。相同构建 save363B 复跑通过。改用 [arb-tree](../scripts/js/arb-tree.cjs) 已有的递归 lstat，保存实际文件树的根、名称、模式、链接数、目标与完整内容。保留所有原用例、EUNSAFEFILE 和文件一致性断言。另检查循环链接时可见节点的完整列表，以及拒绝时原文件身份、修改时间和标记内容不变。
- save403A 前两轮通过，第三轮第 105 项启动 vnpm-api 时与另一个构建链接重叠，收到 ENOENT。原始记录在 `arb-lock-save-s6eid3nj`。构建后单独执行 save403B 连续三轮，每轮 187 组直接对照和 9 项保护均通过。

### P2.10a 配置来源的派生写入

- 参考 `workspaces/config/lib/definitions/{index,definitions}.js` 和 `workspaces/config/lib/index.js` 的 flat getter。遍历对象本身的键时，`global-style`、`legacy-bundling` 会在相应层指定安装布局，`save-exact` 和 `save-prefix` 共同更新保存前缀。仅用测试值核对 `otp` 对 `auth-type` 显示的影响，无账户或远程调用。只更新内存对象，保留配置原文与环境快照。
- roundCfgA 的 573 组有 9 处差异，涉及保存前缀、派生的配置值和时长。derivedA 的 270 对中有 223 处不一致，修复后 270 对全部通过。使用三级依赖的本地注册表固定 45 对安装，分别观察到嵌套、浅层、扁平三种布局和精确、波浪号、脱字符三种写法。逐项比较退出码、流、请求和文件树。
- [check_projection](../scripts/check_config_roundtrip.py)从同一提交读取所有定义。按三个文件位置测试写入、查询、以 JSON 列出、prefix 触发校验、删除和再次列出。每条流程分别由 npm、vnpm 独立完成，再让两者交换读写角色。计时项沿用日志验证并保留原文件。roundCfgB 和 projectSuiteD 各验证 13,752 次调用。511 条流程全程成功，51 条首步非零，11 条后续步骤含非零。各步均比较结果，不因早期拒绝跳过其余验证。复验 2,668 组依赖配置和 286 组可写安装。分节、数组和非标准文本输入需另测。

### P2.10b 配置开关和工作区路由

对应上游 `lib/npm.js` 的 load、execCommandClass、global 和 `lib/base-cmd.js` 的 constructor。配置命令允许查看未验证的值，其他命令验证时可能改变它们。计时在载入期启用，例如文件中 `timing=0` 是非空字符串，后续 `get timing` 输出 false 仍须保留 command:config 计时。`workspace=null` 的长度读取失败可在构造期或执行期发生，短路和帮助优先级不同。

`scripts/check_config_roundtrip.py` 中 6 个开关各 3 种文件形态、10 个边界值、3 种带覆盖的形态，各 4 个命令，另有 24 个空值、帮助和工作区开关的组合。首次 191 键诊断的 2292 组有 141 组不同，分批归入各节。此处 408 组已匹配退出码、双流和文件，计时样例单独保存原文，仅在核对时间戳、耗时范围后替换动态字段。另复核原 307 组路径。

### P2.10c 路径数组与地址转换

对照 `workspaces/config/lib/type-defs.js`、`node_modules/nopt/lib/type-defs.js` 的 validatePath，以及 `workspaces/config/lib/index.js` 逐层 validate。文件的标量路径在 parseField 时展开，原始数组在 nopt 验证时才逐项处理，相对路径按调用目录补全，波浪线使用 home，数组中的 `${HOME}` 保留字面量。路径分节直接判类型错误，URL 先做字符串转换。

`scripts/check_config_roundtrip.py` 比较 6 个路径键、registry 和 replace-registry-host，含 3 层分节、数组、无效选择、原始与验证后查询、编辑和 prefix。首轮 517 组另含日期，出现 98 处不同。本节修正其中 76 组，8 个键的 416 组全匹配。复查 URL 720、校验 191、日期 384、路径 307、读取 353、写入 67 和 2015、分节 668、作用域 432、写入位置 393、未定义值 320 组。

### P2.10d 日期字段和数组

上游 `workspaces/config/lib/parse-field.js` 对标量执行 new Date，即使无效也有 Date 对象，JSON 表示为 null。命令行参数和数组字符串在 `node_modules/nopt/lib/nopt-lib.js` 的 clean 中先去空白，仅可解析的值会变成 Date，更早的文件数组在 config get 仍显示原字符串。nopt 的日期验证还会重新读本地时间表示，负年份可被拒绝，诊断保留 ISO。

`scripts/check_config_roundtrip.py` 的 checked_dates 与 before 基本用例首轮 329 组有 125 处差异。修正后延伸至 396 组均匹配，覆盖 UTC、纽约与加德满都、时钟跳变、重复选择和覆盖、空值、原始拼写、负年份、连续写入与删除、最多 257 项。复核了上一节 416 组、408 组开关及列出的原有配置套件。时区转本地文本依赖本机 Node 和 ICU，脚本固定，仅接收毫秒数与 null，未把未经检查的日期文本传给格式化进程。

### P2.10e 加载和显示初始化失败

上游 `workspaces/config/lib/set-envs.js` 对 editor、node-options、node-gyp 使用最终值，赋给进程环境时可遇到不可转换对象。`workspaces/config/lib/definitions/definitions.js` 对 3 种缓存相关数值或版本、路径拼接、排除列表和搜索词等有逐键操作。scope 转换和同层 before 抑制 min-release-age 的计算均保留原位置，最后才是 `lib/npm.js` 的显示初始化。错误时无缓存、日志或文件编辑，JSON 包含可用的错误码。

早期 14 个键和优先级矩阵合计 1173 组，修正前 498 处差异。本节 12 个键的 1029 组全部匹配，另外 47 处差异都属 globalconfig 与 logs-dir。复核 442 组模板输入、2668 组依赖设置。

同批旧快照 3 次因二进制安装目录不同触发各 40 条 node-gyp 路径差异，均已核对并使用前述同目录布局重排完整验证。另外 4 份旧快照在原版 JS 计时检查失败。labels-92d24y7o 的 registry-29、audit-fix-dwhgkqg7 的 default-engine/registry-2、audit-fix-x5w8hg9h 的 registry-225、audit-fix-fnr8toex 的 registry-213 中相加超出外层计时 6987158、108781、2705605、1498746 纳秒。最后一份首次复测在 audit-fix-fl6s9zsb 的 registry-33 仍多 2168856 纳秒。各自原快照在 4 个逻辑 CPU 上的后续专项复测已匹配，保留失败证据及原计时断言。

### P2.10f 路径赋值、读取、保存与日志初始化

对照 `workspaces/config/lib/index.js` 的 `loadDefaults`、`#loadFile`、`#loadObject`、`save`，`lib/commands/config.js` 的 `edit` 以及 `lib/npm.js` 的 `#load`、`#logsDir` 与 `logPath`。[路径组合](../scripts/check_config_paths.py)连同 [通用输入](../scripts/check_config_roundtrip.py) 992 对，471 对成功、521 对失败。覆盖取消临时环境中的显式路径、传入相同的原始值或不同的数组、项目与用户来源、前缀错误、读写与删除、受控编辑器、旧日志、JSON 与计时。不可打印的分节在正日志限额下会让原版的退出诊断重复，按实际次数比较。

另 18 对 `verbose`、`silly` 及带计时的详细输出均非零。原版的 `node:path` 和 npm 调用栈没有 Lean 调用点，逐一检查五个帧的名称、位置和前后顺序。其余字节、文件快照和状态须一致。计时沿用 [原始记录与时钟检查](../scripts/check_trace.py)。该检查保留两侧输出，不把 JS 栈记为直接相同。

### P2.10g 文件输入覆盖

[文件对照](../scripts/check_config_roundtrip.py)从固定版本 `@npmcli/config/lib/definitions` 枚举 191 个不同的键，逐键检查基本形态的覆盖次数。各组直接对照数量依次为 408、416、396、1,029、992、1,944，合计 5,185。另有 18 对 Node 栈位置专项。基础网格包含在该总数内。重跑 270 对多来源、45 对本地模拟安装与 191 × 3 × 4 × 6 = 13,752 次实际读写调用，保留失败状态序列断言。另复核 URL 720、验证 191、日期 384、路径 307、读取 353、类型写入 2,015、普通写入 67 及 INI 668、432、393、320 对。未据此推断全部配置组合或系统平台均已验证。

### P2.11a 规范化环境键与插值

对照 `workspaces/config/lib/index.js` 的 `loadEnv`、`#loadObject`、`#checkDeprecated` 和 `workspaces/config/lib/parse-field.js`，在 [配置输入](../scripts/check_config_input.py) 中加入 520 对可空列表、468 对 13 个多值键、231 对同名环境变量、69 对环境键插值和 252 对三层文件键插值。共 1,540 对直接相同，含 117 对非零。验证原始 JSON 键序、严格模式和诊断次数。另复核键序 290 对、INI 1,813 对、环境导出 176 组、前缀 3,696 组及 Windows 词法路径 10,401 和 4,725 组。Windows 组仍在 Linux 上显式选用 win32 路径语义。

### P2.11b 日志创建与清理

对照 `lib/npm.js` 的 `#load`、`lib/utils/log-file.js` 和 `test/lib/utils/log-file.js`，新增 [日志限额测试](../scripts/check_log_limits.py)。3,374 个组合对照 JS 比较、减法、格式化及截断，含小数、次正规数、上下溢和非数。CLI 使用 29 种输入、两种目录状态、八条命令。434 对在既有日志规范化后直接一致。28 对分别断言原版栈帧及 vnpm 参数遮盖，2 对单独核对非原始值转换错误的 JS 调用栈。只传配置名，无实际凭据。保留 `.lake/build/config-log-limits-*` 下的原始结果。

原版异步删除与进程退出存在竞争，探索时分别记录直接运行和按 `test/fixtures/mock-npm.js` 等待清理完成的结果。仅在存在旧文件且不是 NaN 时用已有等待入口。首次综合检查漏计等待入口引入的 `wait.cjs:4:18` 栈帧，且开发时把十条警告算成了错误。新增逐条按命令语义断言退出码及完整额外帧，338 对成功、126 对非零。原有日志、目录冲突、并发及配置测试独立复跑。

#### 早期快照复查

- P2 配置写入目标的第二次全量运行在 `check_arborist_fix.py` 的 JS 计时断言处停止。样例 238 的 audit 和 reify 分别为 99,336,514 和 16,445,687 ns，合计超过外层的 113,489,452 ns。原快照四核复跑样例 93 也出现 35,000,021 加 15,978,894 大于 50,928,871 ns。再跑同一断言，334、7、21、12 项均通过。
- P2 工作区排序快照执行 `api_tap.py` 时，libnpmexec 的 `test/registry.js` 输出 28 条结果后达到 30 秒超时并收到 SIGTERM。同一快照复跑通过 27 个文件、98 个导入及 31 个摘要。二者全量复验另行排队，未调整超时或计时条件。
- P2 显示工具快照复验在 `api_arb_tap.py` 的 `test/vnpm-tree-shrinkwrap.js` 第 1370 行停止，`loadActual tests selflink` 的 glob 结果缺六项。保留原断言与完整结果，使用同一快照复跑。

### P2.11c 原始输入与可选文件错误

[配置输入](../scripts/check_config_input.py)和[往返测试](../scripts/check_config_roundtrip.py)对照 `workspaces/config/lib/definitions/definitions.js` 的 `maybeReadFile` 与 `cafile.flatten`，并复用全部 191 个定义的样例。每项取样例及 13 种特殊值去重，分别运行 `config list --json` 和 `get`，对比两条流、退出状态及工作目录树。仅可能生成日志的输入复用原有时间字段规范化并保留原始日志。首次 10,368 对中有六项空或空白值被解析为当前目录，vnpm 误报成功。修复后环境来源 5,049 个成功、133 个状态 1、2 个状态 235，命令行 5,102 个成功、78 个状态 1、4 个状态 235。

用空文件与普通文本模拟可选文件，验证五个来源、缺失、目录、路径中间节点、符号链接、过长名称、重复键、覆盖、插值、冲突、版本、配置写入及失败时无写入。初探 225 对中 125 对缺少读错处理。扩展后 406 对全部匹配，状态 0、1、216、220、235、236 分别有 124、36、49、25、135、37 对。只检验本地读取准备，未覆盖打开成功后读取出错、竞态、特殊设备与其他平台的错误号。设备和管道不主动打开。另复跑前述显示工具快照的 `api_arb_tap.py`，原样通过 216 文件、20,411 计数点的覆盖检查和四份树消费者测试，保留原失败记录并重新排入完整差分。

### P2.11d 项目 prefix 与消息顺序

对照 `workspaces/config/test/index.js` 的 `catch project config prefix error` 及忽略工作区配置断言，以及 `lib/index.js` 中的 `#loadFile` 和 `#loadObject`。初探普通项目 500 对有 288 对差异，追加 144 对涉及工作区和多级提示的用例有 112 对差异。保留全部组合，比较两条流、退出及目录树。修改后 644 对直接一致。第一次集成新增的 Lean 测试时，结构字面量续行缩进有误，修正后完整构建和单测通过。复跑 1,540 对环境输入、180 对配置默认值、528 对终端及 504 和 208 对彩色输出。

#### 进度测试的安装根

Git 属性快照的第二次完整差分在 `check_progress.py` 的三组前台编辑器上停止。逐项复核，退出、原始双流、权限和其余文件内容相同，唯一不同的行是生成的 `home/.npmrc` 中 `node-gyp` 绝对路径。入口改用与其他配置测试相同的临时安装根。原快照使用同目录的 vnpm 复跑 28 对前台和 14 对延迟查询均通过，最新树复核也通过。保留全部参数、原始字节和路径比较，未修改已经在跑的旧快照。

### P2.11e 来源与互斥规则

[冲突矩阵](../scripts/check_config_conflicts.py) 对照 `workspaces/config/test/index.js` 的 `exclusive options conflict` 及 `#loadObject` 和 `isDefault`。覆盖保存类型、结果数量和来源声明等四组搭配。初探 768 对的 360 对差异，来自当前键过早插值或环境来源在合并同名键后才过滤。增加 240 对首个冲突、命令行覆盖、名称合并、早期失败与后续配置文件组合。原始两条流、退出及文件副作用全部一致。联跑依赖配置 2,668 对与完整配置输入，包括日志目录的独立栈帧检查，共 21,837 对。

前述安装根问题在已开跑的包排序和虚拟工作区快照中各重现三次。每项只替换一行对应的绝对路径就能复原另一份原始文件。这一替换只用于定位，差分仍比较原始内容。各自同目录复跑 28 加 14 对通过，完整套件重新排队。

### P2.11f 命令行名称与动态默认值

对照 `workspaces/config/lib/index.js` 的 `loadCLI`、`#loadObject`、`loadDefaults` 及 `lib/parse-field.js`。[名称矩阵](../scripts/check_config_names.py)直接对照所有 191 项定义的参数、警告、错误、继承值、键序和完整 JSON 字符串。探测时 3,930 个记录均缺少名称插值。接入解析后剩 6 例动态路径覆盖，原因是两个别名先被合并。补上默认层的首次赋值、单层第二次赋值位置和末值覆盖，增加 90 组三次写入与混合顺序，4,020 个记录全部匹配。探针仍比较完整键序，按实际显示规则将 JS 未定义的属性从序列化对象中省去。

- 288 对命令行原始名称、冲突和插值组合最初有 122 对差异。增加 720 对标量、数组、空值及嵌套插值后发现重复布尔工作区值的 4 个分派错误。保留数组形态后两组全部匹配，分别为 128 和 329 个成功。
- 480 对命令行、环境、项目和用户文件中的路径赋值最初有 180 对不同。处理两条动态默认路径后 420 对成功、60 对预期失败，完整配置列表和文件树一致。首轮 Lean 构建误写了 `renderEvent` 命名空间，已纠正。复核 7,331 组命令选项、10,106 组 URL、2,662 组数字、1,842 组时区、14,460 组生成日期、10,401 组 Windows 路径、4,725 组 Windows 字段、3,696 个默认路径、176 组环境，以及 1,008、1,540、644 对配置回归。Windows 路径为 Linux 上的输入模拟。
- 进度测试的安装根差异另见依赖来源、Git 引用、相对包路径及工作区名称快照，每份均只影响三个前台编辑器用例。核查原始字节后四份分别同目录复跑前台和延迟查询，均通过并重新排队。

### P5 中文工作树编码

- [检查器](../scripts/check_git_pages.py)由隔离目录中的 [C 测试程序](../scripts/git_codepoints.c)按 UTF‑32LE 标量读取本机 glibc 2.37 的 iconv。每一别名都与主名称比较所有行。Lean 的 `dataProbe gitEncodingRows` 输出有序的标量、长度和原始字节。空映射有记录，无法表示的标量无记录，比较时保留全部字节。默认检查同时逐字节复查 [紧凑表](../Vnpm/Archive/GitPageData.lean)。维护时才用 `python3 scripts/check_git_pages.py --write` 显式生成，随后重建 `dataProbe` 并运行不带参数的检查。不同系统的映射差异须单独审查。
- 4 个主名称共检查 4,448,256 个标量。GB18030 在 U+20087、20089、200CC、215D7、2298F、241FE 有双字节映射，基本平面另有 24 个不能转换的私用字符。表格按平面和 64 字符块保存连续指针、缺失区和离散映射，其中 1,182 个不同的离散块。产品仅通过 Lean 查表，不加载测试转换库。
- [Git 检出](../scripts/check_git_attributes.py)使用 17 个有效名、6 个对照名、68 个输入、3 组属性。4,692 项与 Git 2.43 的 checkout-index 相同。另将 7 组属性分别用于 pack、install，14 对输出流、退出状态、归档字节、落盘文件和源快照一致。用例关联 `test/lib/commands/view.js` 的 package from git 及 `@npmcli/git/lib/clone.js`，只访问临时 file 仓库。

### P5 日文与韩文工作树编码

- 逐一检查 glibc 编码别名与 [Lean 输出](../Tests/GitAttributes.lean)。本组 9 套映射共 10,008,576 个标量，累计 13 套 50 个名称。首次生成时对 JOHAB 的全 ASCII 恒等检查失败。U+005C 不可表示，U+20A9 转为 0x5C。IBM932 和 IBM943 分别将 26、28、127 转成 127、26、28。现按精确字节检查这三张表，原四张表的 ASCII 检查保留。
- [检出测试](../scripts/check_git_attributes.py)覆盖组合假名、兼容字符、韩文音节与字母、半角和全角符号、空映射、非法 UTF‑8 和原始控制字符。44 个名称 × 42 个文件 × 3 组属性，另对 3 个有 ASCII 例外的编码逐个检出 128 个字符 × 3 组属性。7 组 pack 与 install 对每份归档和安装树的 531 个文件逐字节检查，流、退出状态、临时文件与源快照全部匹配。

### P5 Windows、DOS、Macintosh、KOI8 和 ASCII 工作树编码

- [表检查](../scripts/check_git_pages.py)增加 25 个主名称与 50 个别名。38 个主名称累计 42,258,432 个标量。即使字符集通常以单字节保存，glibc 的 CP1255 和 CP1258 对部分预组合字符也会输出多个字节。对照原始字节复查，例如 U+FB2C 输出 F9 CC D1，U+1EA5 输出 E2 EC。
- [检出测试](../scripts/check_git_attributes.py)对 75 个名称和 7 个对照名分别检出 45 份文件，另检查 CP1255 与 CP1258 的 U+FB1D 至 U+FB4F 和 U+1EA0 至 U+1EF9。三种属性组合共 11,916 份文件与 Git 一致。所有主名称另进入 7 组 pack 和 install，14 对原始结果和每组 528 份文件匹配。

### P5 ISO‑8859 变体

- [紧凑表](../Vnpm/Archive/GitPageData.lean) 共 3,777 个离散块。按主名称累计比较 57,827,328 个 Unicode 标量，另检查所有别名。名称带版本号时也逐一复查，例如本机的 ISO_8859-7:1987 和 ISO_8859-7:2003 指向相同输出。
- [检出对照](../scripts/check_git_attributes.py)使用 113 个名称与 7 个对照名，37 类输入和 3 种属性组合，全部 13,320 份文件逐字节一致。7 组 pack 和 install 覆盖 14 个主名称，每组 297 份文件。14 对流、状态、归档、安装树、源快照和临时文件匹配。

### P5 标签与 UCS 变体

- [原单字节路径](../Vnpm/Archive/GitLegacyEncoding.lean)和 UCS‑2 在 glibc 基线上消耗 U+E0000 至 U+E007F，不输出对应字节。其他字符不能转换时保留整个原文件，含标签。空文件不写标记，全部由标签构成的非空文件在 UNICODE 和 CSUNICODE 下写入 FF FE。首次对 7 个名称分别输入两侧为 ASCII、两侧为 é、前置欧元、前置汉字和单独标签，21 处差异已清零。
- 扩展测试首轮又发现 F4 90 80 80 在 UCS4 下输出 00 11 00 00。[UCS‑4 读取器](../Vnpm/Archive/GitUcs4.lean)按 Git 在本机调用的转换行为保留一到六字节的历史输入，拒绝超长形式、截断、错误续字节和代理区。仅适用于对应工作树编码，通用 UTF‑8 及 UTF‑32 逻辑保持原样。
- [标签组](../scripts/check_git_attributes.py) 7,380 份、UCS‑4 组 5,403 份检出逐字节匹配。两组各 7 次 pack 和 7 次 install，每组分别 659 份、223 份文件。另复跑旧单字节与 UCS 的 4,398 份及宽字符的 5,474 份检出。

### P2.12a 连续赋值的配置列表

- [连续写入](../scripts/check_config_edits.py)对应 `test/lib/commands/config.js` 的 config set key1 value1 key2=value2 key3、`workspaces/config/lib/index.js` 的 validate 和 `nopt/lib/nopt-lib.js` 的 clean。omit 与 include 的标量校验失败后，nopt 取空结果的首项，保留值为 undefined 的自有属性。随后赋值再次校验同一层。使用不同顺序、重复、删除、非法值及目标文件验证。初次 156 处标准错误流差异均已消除，240 对零退出、90 对非零退出，写回字节、文件模式和两路输出均匹配。
- 较早的配置目标批次再次遇到原版 `check_arborist_repair_errors` 计时断言，66,577,655 + 62,700,044 比 126,975,829 多 2,301,870 ns。同一快照四核复跑通过 224 组、24 组立即请求、24 组普通模式及 27 组脚本断言。较早的 Git 属性批次在 `check_arborist_fix` 中 52,194,832 + 18,904,934 比 70,979,794 多 119,972 ns，同一快照四核复跑通过 334、7、21、12 组。保留原始计时和断言，两批均已重新安排完整验证。

### P2.12b INI 数组分节、空位与读写

- 对照 `ini/lib/ini.js`、`workspaces/config/lib/parse-field.js`、`nopt/lib/nopt-lib.js` 和 `test/lib/commands/config.js` 的读取、赋值及删除。[编辑组](../scripts/check_config_edits.py) 640 对初见 39 处差异，连续赋值修复后剩 33 处。另 792 对分节和引号对象初见 280 处差异。INI 的点分节会创建没有原型的对象，即使 JSON 相同，其字符串转换也与普通对象不同。记录数组索引的分节来源后，前两组合计剩 4 处 omit 读取差异。
- 另外 588 对覆盖空位、显式 null、length 扩展、嵌套分节、文件路径和目录，发现 8 处差异。依赖选项继承、重建和路径报错都要保留数组身份。三组共 1,251 对零退出、769 对非零退出，原始输出、退出和文件均匹配。复跑 6,998 项 INI、9 对无效长度、12 项超限无写入拒绝及配置文件、作用域、路径和 undefined 的 668、432、393、320 对。
- 旧显示批次在 `api_arb_tap.py` 遇到 `creation_events` 未观察到并发建目录。原快照执行 `taskset --cpu-list 48-63 bash scripts/loopback.sh python3 scripts/api_arb_tap.py` 通过 60 个原测文件、163 个补充文件及消费者。Git 单字节编码、打包扩展通配和工作区排序的旧批次各遇 3 处编辑模板中 node-gyp 的绝对安装根差异。相同安装根下各复跑 28 个前台显示与 14 个延迟进度测试通过。保留比较和失败记录，已重排完整验证。

### P2.12c 覆盖定义清单的数组读取与写回

- 从固定导出的 `workspaces/config/lib/definitions` 取全部 191 个键。[数组测试](../scripts/check_config_edits.py)覆盖直接分节、带空位的深层分节、延长 length、带子节的 JSON 对象及自有 toString，每种执行 get、config list --json、prefix 和两次配置赋值。[入口](../scripts/check_config_roundtrip.py)核对每个键的覆盖数，timing 和 logs-max 使用原有的计时原件与字段比较。
- 首轮 min-release-age-exclude 有 9 处错误流差异和 3 处退出与标准输出差异。该字段在校验前执行 `flatMap(v => String(v).split(','))`，即使同层存在 before 也会触发对象转换。修正后 2,923 对零退出和 897 对非零退出全部匹配。

### P2.12d 空父节点与错误次序

- 对照 `ini/lib/ini.js` 的两轮解析、`workspaces/config/lib/index.js` 的 loadFile 和 `test/lib/commands/config.js`。[首轮](../scripts/check_ini.py)从用户配置输入 308 对，168 对不同，其中 22 对出现了磁盘差异。保留 JS 对显式 null 的对象判断，分别在最后一次赋值和下一步自有属性查询时失败。先前的 length 错误优先于整个点分节处理。
- 修正后 308 对中 64 对成功、244 对报错均匹配。扩至项目、用户和全局层的单独及两两组合共 978 对，208 对成功、770 对报错。再加入三层同时存在的 81 对，完整 1,059 对的退出、原始两路输出与文件快照匹配。新增 `iniResult` 比较 634 份结果或错误消息，原有 6,998 项、长度、超限无写入和配置文件比较均保留并复跑。

### P2.12e 数组的 length 属性

- 对照 `ini/lib/ini.js` 的方括号处理与数组长度赋值。[长度组](../scripts/check_ini.py) 的 512 项最初有 153 处差异，114 项拒绝了可以转换的值，33 项应在转成原始值时失败，6 项把无效长度归为分配上限。保留 JS 数组自有的 length 语义，字符串转换递归进入数组，普通对象只查自身的 toString。先检查 0 至 2³²−1 的整数范围，再检查本地分配预算。
- 新增 300 对跨三种配置文件的读取、列表、修改、删除和 prefix，其中 135 对成功、165 对报错，全部匹配。512 项加入 `iniResult` 后共 1,146 项，另复跑原有 6,998 项及 1,059 对空父节点、9 对非法长度、12 项超限拒绝和各类读写。分配上限内外的大长度边界 2³²−1 仅作 Lean 侧拒绝断言，原版只执行小规模或本身无效的值。
- 较早的工作区发布验证在 `check_arborist_fix` 的原版 default-engine 第 4 对遇到计时断言，101,335,768 + 53,388,849 比 153,458,561 多 1,266,056 ns。原始 JS 记录保留，同快照固定 CPU 68–71 的 334、7、21 和 12 组均通过，完整套件已重排。

### P2.12f 数组成员的内部结构

- [嵌套组](../scripts/check_config_edits.py)对照 `ini/lib/ini.js`、`nopt/lib/nopt-lib.js`、`nopt/lib/type-defs.js` 与 `test/lib/commands/config.js`。16 个字段、12 类嵌套输入、4 种命令。首轮 119 对差异中，99 对涉及数组内分节，16 对涉及日期，4 对涉及数字。按索引路径保留对象来源后剩 24 对错误流差异，包含 4 对日期先多发出一条警告。
- 日期预处理已逐顶层元素准备结果，校验不能再拆开内部数组。值被替换时须放弃旧日期视图。数字验证按 JS 数值转换处理空数组和单项数组。修正后 496 对成功、272 对失败的全部可观察结果均匹配。另有 720 对数字和日期输入中 3 对 lockfile-version 枚举差异，留待下一步。

### P2.12g 枚举、显示等级与配置赋值

- 对照 `nopt/lib/nopt-lib.js` 的 clean 与 validate、`lib/utils/display.js` 的 LEVEL_OPTIONS、`lib/commands/config.js` 的 set。原版定义中 19 个静态枚举共 67 个非空字面值，含 lockfile-version 分别以数字和字符串声明的 1、2、3。动态选项 local-address 从同一导出读取。[枚举测试](../scripts/check_config_edits.py) 初次 828 对有 362 处差异，另 720 对数字日期有 3 处差异。按类型比较并修剪校验视图后合计剩 24 处日志差异。
- 显示模块在校验前用属性名取等级，单元素数组也能选中等级。另加 144 对配置赋值后还剩 2 对清理消息早于警告，修正无文件输出时的显示次序后 1,692 对匹配。另 60 对启用调试文件，18 对计时行过早，改为在已收集的赋值消息后插入计时行。保留自由文本、混合及歧义参数隐藏。只有已知开关和固定枚举允许记录，显示完整标题还要求所有赋值使用单个等号且参数向量相同。任意配置文本的日志字节兼容仍有限制。
- [默认入口](../scripts/check_config_roundtrip.py) 跑通 1,668 对固定输入（1,573 对成功、95 对失败）、本机 36 对动态输入（含额外无效值）和 60 对带文件输入。沿用 [check_trace](../scripts/check_trace.py) 对原始流、文件、调用时间戳和持续时间的检查。复跑原有 108 对命令、54 对目录冲突、18 组原版栈、5 组异步清理、4 组 ci、10 项保护及 32 路并发写入。
- 较早的相对路径打包快照在 libnpmexec 的 `test/registry.js` 用例 packages with different versions in the global tree 超过 30 秒，报告 30,126.639 ms。在同快照用 `taskset --cpu-list 24-39` 执行原 `scripts/api_tap.py` 的十个 libnpm 工作区及 config，118 个文件均通过，含 libnpmexec 的 27 个。保留限时、断言和原始失败记录，已重排完整验证。

### P2.12h 数字数组的来源与校验

- 对照 `workspaces/config/test/index.js` 的 `umask`、`load from files and environment variables`，以及 `parse-field.js`、`umask.js` 和 nopt 的 clean。数组文本不会走标量的环境展开，空白文本转成 0。掩码的八进制字符串 07777 第一次得到 4095，第二次作为数值校验会触发超范围警告。数值 511.9 则取整到 511。
- [输入构造](../scripts/check_config_edits.py)由[配置回归](../scripts/check_config_roundtrip.py)调用。六个键各用 44 组数字和三种命令，共 792 对。另有 176 对变量引用、间接引用和两种选项位置，均正常退出。191 个键各 16 对包含制表符和不换行空格的输入，2,882 对正常、174 对同样失败。逐对比较流、状态、文件内容及模式。计时相关键使用已有日志校验。
- 初次 684 对数字格式中有 109 对差异。扩展的掩码样例又发现较长数字溢出时数组字符串错误地显示为空。以上用例和 3,056 对空白输入均在修正后重跑。未运行真实注册表或依赖安装脚本。

### P2.13a 配置对象和子进程

- 对照 `workspaces/config/lib/set-envs.js`、`workspaces/config/test/index.js`、`lib/commands/run.js` 和 `@npmcli/run-script/lib/make-spawn-args.js`。原始数组与单个相同成员的标量不相等。before 的日期对象不能导出，原始数组和布尔值可以导出。直接赋给 EDITOR、NODE_OPTIONS、npm_config_node_gyp 的值在普通对象上保留原类型，传给子进程时由 String 转换。
- [新增入口](../scripts/check_env_views.py)逐个核对完整的环境对象和字符串映射。191 个定义中，构造路径用的三个键分别用五种标量，其余键各九种文件输入。另有 1,248 个继承场景、72 个语言环境场景。测试启动器会在缺少区域设置时向 Node 补入 LC_CTYPE=C.UTF-8，初测导致 unicode=false 两端默认值不同。加载定义前将测试进程的三个语言环境变量与输入逐项对齐，保留未设置和多个显式值的对照。未修改原环境断言。
- [受控脚本](../scripts/check_run.py)通过 shell 内建 printf 读取选定变量，不调用所配置的任何编辑器或构建器。首次 110 对中单个相对路径数组落回内置路径。修正后扩展到 132 对，全套 run 和生命周期共 660 对通过。原 176 组环境测试仍通过。P2.12h 验证时另跑了完整 INI 和配置投影套件，其中 191 个键的三来源写回周期全部匹配。
- P5 检出排序的独立快照在原版 Node 执行 `check_pack_patterns.check_extended` 的 128 组列表时超过原 40 秒限制。保留超时结果，同一快照限定在逻辑处理器 16–27，原入口 `check_pack_patterns` 全部通过，已原样重新排入完整回归。

### P11.13u 版本相同的不同归档

- 对照 `workspaces/arborist/lib/diff.js` 和 `lib/commands/install.js`。标准版与扩展版都在 Linux x64 上各构建两次，归档逐字节相同，分别验证 1,240 和 2,440 个文件。每版各 6 对安装变更、204 项启动器检查和 52 对项目命令通过。扩展版的 8 组 API 使用方各验证 462 项，另有 72 对 Arborist 命令。重建的两种归档均留在忽略目录，摘要见[性能记录](PERFORMANCE.md)。
- 扩展版回归新增项目和全局两条流程。各流程先装标准版，换成扩展版，分别在临时目录移除一个 vnpx、vnpm-arborist 链接并重装修复，退回标准版，再切回扩展版并卸载。从第二步开始由刚安装的程序替换自身。两端在相同绝对路径上轮换独立的项目、配置、缓存和全局前缀。每步逐字节比较标准流、核对退出码以及含权限和符号链接的目录快照。缓存仅沿用已有的时间戳校验。独立核查同版本 change、安装清单、旧版专有文件与卸载结果。14 对通过。
- P5 扩展 glob 的完整快照中，原版 `labels-k9e9c9lk/preview/registry-4/js` 的 audit 30,706,166 ns 和 reify 14,278,791 ns 合计比外层 44,915,079 ns 多 69,878 ns。在处理器 58–59 的复跑中，另一项 `labels-cpdhhq8l/preview/registry-32/js` 的 36,087,184 与 19,195,160 ns 合计也超过 54,465,615 ns。上游 `workspaces/arborist/lib/arborist/index.js` 在结束 audit 计时前调用 reify，事件顺序可用现有 `check_arborist_overlap.py` 复核。两次原始失败均保留。处理器 64–71 的同快照完整 labels 入口通过并重新排入全量回归，未改计时标准。

### P3 包名的默认小写映射

对照固定导出的 `node_modules/validate-npm-package-name/lib/index.js` 和同目录内置模块列表。原实现在新增 6,099 个包名中有 5,851 个比较不一致。例如 `async_hooKs` 因 URL 字符非法而被拒绝，仍须依次给出内置模块与大写警告。修正后上面所有包名及既有 670 个包名和 949 个注册表规格均一致，按顺序比较全部错误、警告及两种有效性标志。

`scripts/check_spec.py` 调用 `check_lowercase.py`，在固定 Node 运行时重建并逐字比较 `Vnpm/Data/LowerData.lean`。单独复核可把 `python3 scripts/lowercase_data.py` 的标准输出与该文件比较。由 Node 的默认小写和 Unicode 属性得到区间表，保留运行时版本检查。272 批核对所有标量的输出、码点个数、Cased 与 Case_Ignorable 合成状态，跳过 UTF-16 代理码位。另测 5,188 条含双属性字符、跨多个忽略字符、连续 Σ 和长展开的文本。升级 Node 时应审查 Unicode 数据差异。

### P2.13b 环境键的导入与再导出

固定 `workspaces/config/lib/index.js` 的 `loadEnv` 和 `lib/set-envs.js`。例如 `npm_config_PACKAGE_LOCK` 与 `NPM_CONFIG_package_lock` 解析为同一键，原来使用的 ASCII 小写遗漏了 Kelvin 符号。初步 256 组导出试验定位到 87 个差异，修正后清零。默认差分把 32 种拼写各组合八种来源和覆盖情形，固定两种前缀避免测试生成器提前合并同名属性。保留原 3,027 组环境对象和进程字符串比较，并对全部 3,283 组逐项比较 `Object.entries(config.data.get('env').raw)`。新增 208 组 CLI 覆盖读取、列表、文件来源和固定 printf 脚本，比较输出、退出和文件。配置库在原 187 和 755 个直接对照之外增加 80 个载入对照和 896 个导出对照，保留 10 和 5 个错误路径检查。

### P11.13v 依赖键的计算次数

复核 `workspaces/arborist/test/node.js` 和 `edge.js` 所涉声明、替换和查询。保留测试中每个显式构造的五项声明数据，新增等式字段。新增 5 类行顺序、重复、大写、作用域名、未命中、改名和复用测试。固定归档及回环嵌套依赖在 P2.13b 与本阶段的构建上各自与 npm 逐轮对照。[测量方法和原始目录](PERFORMANCE.md)记录了冷页准备失败及完整重跑。

### P11.13w NFKD 与默认小写的先后关系

对照 `workspaces/arborist/lib/case-insensitive-map.js` 的字符串分支和 `test/case-insensitive-map.js` 的构造、追加及查找场景。`python3 scripts/nfkd_data.py` 输出 `Vnpm/Data/NfkdData.lean`，默认差分重建并核对全文。5,914 个非韩文标量需分解，另用算术处理 11,172 个韩文音节。用 U+0334 和 U+0345 两个不同的非零组合等级检测已分解字符的重排，再按两两归一化后的顺序给 964 个非起始字符划分 55 个相对等级。表的数值只用于比较大小和相等。

固定导出的 1,080 组原声明对照保留。新增探针核对 1,112,064 个标量的 NFKD、最终小写键及两者的长度，逐对比较 929,296 个有序组合和 5,926 个边界或长字符串。这些是运行时比较，未验证外部 Unicode 数据的制定过程。

### P11.13x 同一依赖名的不同拼写

只读对照 `workspaces/arborist/lib/{case-insensitive-map,node}.js`、`lib/commands/ls.js` 和现有声明、节点及 flags 入口。[矩阵](../scripts/check_slot_names.py)双向交换大小写、组合符号、全角、补充平面、Hangul、作用域和易混淆但不相等的拼写。比较 Map 查询和遍历顺序、工作区覆盖与声明校验、根和嵌套节点、链接、缺失边、无效版本、保护关系及 flags。直接输入 32 / 384 / 640 / 640 组匹配，原有 1,080 声明、224 树、524 flags、162 overrides 也匹配。

对每个方向比较 `ls --json --all`、`ls --all`、`query '*' --json`、`explain <name> --json`，另用 lockfile v3 将 ls JSON 与 query 重跑为 `--package-lock-only`。384 组退出码、原始输出和文件副作用一致。先前 160 组初探有 116 组不同，修键后完整矩阵有 24 组 ls 输出次序不同，补入已安装与缺失项的英语排序后归零。另在两个不同名称同时占用真实目录或锁文件条目的 384 组诊断中发现 176 组差异，单独保留跟进。

### P11.13y 查询排序与属性

按 `workspaces/arborist/lib/query-selector-all.js` 的 attributeOperator、attributeMatch 和最终 location 排序核对。由 [check_query_cli.py](../scripts/check_query_cli.py) 生成双向区分结果的大小写、终结 sigma、组合点、全角、Deseret 等 12 组名称，覆盖字符串及数组属性、6 种操作符、区分大小写、缺失与混合选择。每组分别使用真实目录和 lockfile v3。初探 216 组中 148 组不同，修复后匹配，增加 `~=` 后 240 组仍全部匹配。原 210 个 query 命令、1,100 个内存选择器结果也匹配。命令测试固定 UV_THREADPOOL_SIZE 为 1，保留完整退出码、输出与文件比较。

### P11.13z 父包、子树与登记顺序

依据 `workspaces/arborist/lib/node.js` 的 root setter 及 `arborist/load-{actual,virtual}.js`，在[节点矩阵](../scripts/check_slot_names.py)比较完整 inventory、父包、文件系统父包、链接、边与 flags。旧实现双包 768 组中的树与标志各有 440 组不同，修复后 768 组与新增三包 702 组全部匹配。另检查原树 224、flags 524、overrides 162、实际目录 125、虚拟树 294 组。

同一项目同时含两种拼写，两个方向各比较实际目录和 lock v3 下的 ls 文本、JSON 和 query。P11.13x 记录的 176/384 组差异在 P11.13y 和本项修复后，默认并发仍有 3 组磁盘 query 的胜出目录不同。单独重复第 56、176、218 个输入（从 0 编号）各 40 次，有 4/120 次不同。复现用 `list(duplicate_slots(serialized=False))` 代入 `check_cases` 的原始隔离环境，比较所有输出。上游的 readdirScoped 后并发读取清单，登记次序可变化。新回归矩阵用相同的 `UV_THREADPOOL_SIZE=1` 固定两端输入次序，384/384 通过；两种登记顺序在纯构造器测试中均逐项比较。未修改原有测试，也未把默认并发计作通过。

### P11.14e 名称选择与 linked 工作区

按 `workspaces/arborist/lib/arborist/load-actual.js` 的 #linkActualWorkspaces 及 `lib/commands/{ls,query,explain}.js` 核对[工作区拼写矩阵](../scripts/check_workspace_names.py)。单工作区 624 组、双工作区 672 组比较磁盘和锁文件的 ls、query，再用实际目录 explain。A/B 大小写、组合重音、作用域、全角及不同键均包含。用原名、路径、反向多选、禁用工作区和包含根包区分目标选择及显示。

另 720 组指定 `--install-strategy=linked`，覆盖现有别名链接、两个虚拟位置、混合、显式声明、双方已有链接和普通依赖占位。旧实现有 330 组差异，按实际根子项和已补链接分配位置后归零。三组共 2,016 个命令的退出、双流与文件比较全部一致。两端固定单个 libuv 工作线程。

### P2.14a 原始路径取父目录

上游配置从 node 可执行文件目录派生默认前缀，并向上查找项目。原有 `winPaths` 先 resolve，[新增入口](../scripts/check_config_windows.py) `winParents` 直接取 dirname，并比较从原字符串到首个不动点的完整序列。7,440 个确定性组合、3,600 个固定种子样例，涉及空输入、相对盘符、多余斜杠、反斜杠、共享名、设备名、点分量和多字节字符。原实现直接父目录 10,312 组、目录链 10,821 组不同。修复后 11,040 组完全匹配。仅测试字符串计算，未打开样本路径或连接共享目录。

### P2.14b 盘符与 UNC 工作目录

[check_config_windows.py](../scripts/check_config_windows.py) 的 `winDrives` 在独立 Node 进程内给 `path.win32.resolve` 提供模拟的 cwd 和盘符目录，大小写盘符读到相同的值。同步比较后恢复原对象。9 种当前目录，6 组盘符映射，每组 145 种参数。覆盖无参数、仅盘符、绝对分量、不同盘符、空记录和多个相对分量。无挂载、切目录或访问共享盘操作。原来 906 组不同，全部集中在 UNC 或设备命名空间。修复后 7,830 组及原三组 26,166 个输入匹配。尚未验证 Windows 原生进程环境与文件系统。

### P11.13aa 启动器相对路径

[relative_entries](../scripts/check_launchers.py)给两种 Bash 启动器提供四种 CDPATH、五种相对入口、版本和受控参数或标准输入。包括目录链接、多个相对链接、路径内的点分量和末尾换行。原来 80 组中 56 组不同。按 npm-cli.js 和 npx-cli.js 基线原样比较进程退出、双流和临时项目快照后全部匹配。另跑既有入口、信号、前缀和平台模拟，完整检查通过。未在原生 Windows、WSL 或 macOS 上运行。

以 `scripts/smoke.py --fixture-registry` 重跑 original、development、packed。三者都执行全部 7 份原测并以状态 1 结束。各自仅 `test/large-install.js` 失败。有锁安装在隔离镜像缺 zod-to-json-schema@3.21.4，无锁安装缺 @emotion/react。1,178 个 URL 中有 109 份归档在固定夹具中找到相同字节。保留上游的两个失败断言，没有用合成样本替代。

### completion 的数值位置

跟随 `lib/commands/completion.js` 对命令行和参数列表分别切片、再按属性名读取词的顺序，补充 `test/lib/commands/completion.js` 的中间位置与选项分支。诊断的首轮 278 组有 107 组差异。修复后增加 7 组负值截断为零的输入，`scripts/check_completion.py` 中 285 组及原 88 组的退出码、双流和文件系统一致，隔离 Bash 回调通过。位置由环境变量以字符串传入，覆盖换行、不换行空格与 BOM 等分隔符。

### P11.13aa 分发复查

通过 `scripts/package_release.py` 和 `scripts/check_release.py` 的 Linux x64 结果如下，归档各生成两次且逐字节相同。

| 内容 | 条目 | 字节 | SHA-256 |
| --- | ---: | ---: | --- |
| 标准 | 1,240 | 17,378,463 | `9a92b6928432295a899b11593bb05ea4f4aa603753c0cfd4a18408d752a0a6c5` |
| 含工作区 | 2,440 | 29,492,862 | `e22225b85efbf950d36ec8ca3969cde7b285c17af2abc5bc19df3aa429c88801` |

每版各跑 6 对本地与全局安装、重装、ci、移除序列和 204 项启动器核对。含工作区版还比较 1,848 项描述符并运行 36 条 Arborist 命令，跨版本切换、启动文件缺失修复和移除共 14 对命令。性能比较的程序哈希和失败复现说明见[记录](PERFORMANCE.md)。

### completion 的 UTF-16 边界

`lib/commands/completion.js` 的 `partialWordRaw.slice` 与 `wrap` 都在 UTF-16 单元上操作，`lib/commands/run.js` 对 Fish 附带的脚本正文截取前 30 个单元。用 `scripts/check_completion.py` 的 `spelling_cases` 在临时包内声明脚本，只请求补全，不执行脚本。修复前 37/425 有差异，修复后 425/425 一致。包括与当前词不同的命令行、共用及不共用高代理项的码点、真正的 U+FFFD、转义空格与单引号。全部 798 组退出码、双流、文件系统及隔离 Bash 回调通过。

### Fish 描述的第 30 个单元

以 `lib/commands/run.js` 的描述截取为准，在 `scripts/check_completion.py` 的 `fish_description_cases` 中组合 4 类填充和 12 种长度、每包 10 个脚本，在普通模式和 Fish 模式下比较 96 对真实命令。正文含 U+10000 与 U+10FFFF、换行、制表符、实际 U+FFFD 和双单元字符，不执行这些脚本。

### install 和 link 的补全

`test/lib/commands/install.js` 的 `completion to folder - has a match` 调用静态方法，输入 `./ar` 时结果为 `arborist`。真实命令还会经 `lib/commands/completion.js` 的 `wrap` 检查原始前缀，此时没有输出。Lean 单测分别断言这两步，并覆盖无效目录、多匹配、空前缀和 URL。对照 `test/lib/commands/link.js` 的 `completion`，保留普通文件、顶层作用域及悬空链接。`scripts/check_completion.py` 在项目和临时全局目录中比较 216 对真实命令，涵盖别名、负例、链接、隐藏条目和半个代理对，修复前 104 组差异，修复后全部一致。

### 已安装树与补全的继承

对应 `lib/utils/installed-deep.js`、`test/lib/commands/ls.js` 的 `completion` 以及 `lib/commands/ll.js` 与 `install-test.js`。先取全局树。若其父目录缺失导致加载失败，整个补全无输出。全局包从深度 0 开始，普通本地直接依赖从 1 开始。对照空片段时全局数组的逗号拼接、重复项保留和带片段时数组没有 `startsWith` 引起的空结果。普通字符串按首次出现去重。

`scripts/check_completion.py` 新增 528 组命令和别名、285 组 CLI 及环境选择、162 组实体树和链接布局，涵盖缺少全局目录、作用域、工作区、损坏清单、嵌套同名包和不同深度。原行为分别在前两组有 44、120 处差异。补齐继承后全部通过，安装和链接组另增 68 组。检查的是原命令的输出、退出状态和文件系统，未触发生命周期。

### 分发基准所在批次的计时复核

2026-12-24 的完整差分中 `scripts/check_arborist_fix.py` 的 `reify inside audit` 断言失败。原始耗时为 125,829,789 ns 总计、100,377,745 ns audit、25,523,010 ns reify，后二者之和超出总计 70,966 ns。同一候选和同一基线在逻辑处理器 68–71 单独运行原 `check_fix` 通过，含 80 组并发及 224 组直接用例。完整套件另行从头运行，保留失败记录和原计时断言。

### 补全目录与选项查找

`lib/commands/completion.js` 的 `configCompl`、`isFlag` 使用没有 dotAll 的模式。失败时当前词读取第 1 项，前一个词读取第 2 项，错误先于空定义集合。换行包括 LF、CR、U+2028 和 U+2029，水平或垂直制表符不属于此类。查找先匹配正式名，再按定义顺序匹配别名。

`scripts/check_completion.py` 通过 `help_data.metadata` 获取命令描述，固定生成数量。992 组涵盖每个不同命令前缀、所有别名和各级子命令，536 组含自定义选项与否定前缀，112 组检查终止符和错误优先级。选项组首轮有 80 处差异，修复后与全部在先补全用例一起通过，目录只在基线的隔离导出中读取。

### view 字段补全

对照 `test/lib/commands/view.js` 的 `completion` 和 `no package completion`。按 `lib/commands/view.js` 的 `getCompletionFields` 遍历，不展示以 `_` 开头或含点的键。命令参数中有包名后按默认标签查找版本，即使给出了其他版本号。先在 96 组目录输入上复核，包括不完整与缺少清单的输入。原先 72 组文件归档均有输出或缓存差异，另加入 27 组损坏及缺失文件。386 组回环数据覆盖命令别名、标签、嵌套记录、版本比较、无效数据、错误与消息，逐项比较进程、文件和 HTTP 请求。

使用已有 `scripts/check_fetch.py` 的归档索引核对，仅为新组 `completion-archive` 启用已有的 pacote 行时间规则。原始字节和起止时间留在 `.lake/build/completion-archive-raw/`。逐行验证校验值及写入时间范围，替换唯一的时间片段和随之变化的校验值，其余字节、文件权限和响应照常比较。

### POSIX 可执行路径的父目录

`workspaces/config/lib/index.js` 中的 `loadGlobalPrefix` 按平台参数决定取一层还是两层父目录，底层 `dirname` 由宿主机提供。依据 `workspaces/config/test/index.js` 的 `finding the global prefix` 扩展 `scripts/check_env.py`，组合相对可执行路径、连续分隔符、点号、原始环境变量、主目录、Unicode 与暂存目录。7,088 组新增输入中，修复前 1,721 组只差原始前缀，4,074 组同时影响解析后的配置。修复后原始前缀、prefix、globalconfig 和 global-ignore-file 在 10,784 组中一致。另有 10,129 组直接比较 Node `path.posix.dirname` 一次和两次的结果。Linux 中的 win32 平台参数和四项 `path.win32` 对照不能替代原生 Windows。

### 用户代理的字符串替换

按 `workspaces/config/lib/definitions/definitions.js` 的 `user-agent.flatten`，同一轮的所有匹配都相对于该轮输入，匹配原文保留大小写。无捕获的数字引用原样保留。`scripts/check_env.py` 枚举短替换串和混合模板，与固定上游的实际配置定义比较 5,670 组。`scripts/check_run.py` 新增 270 组，通过 CLI 参数、环境和项目配置分别传值。脚本只用固定 printf 输出两个加引号的环境字段，初始每种来源各 44 组差异。修复后 270 组和已有用例一起通过，合计 930 组，含双流、状态、事件顺序和文件。

### P2.15b 配置库 user-agent 入口

`workspaces/config-agent.cjs` 区分原始字符串与需要 JS 回调或转换的值。`Tests/Api.lean` 覆盖同轮重复匹配、后缀、下一轮变量、字面美元与非法类型。保留旧协议断言。运行 `scripts/check_api_config.py` 的 `check_config_agent_api` 与 `check_config_integrated_api`，以及 `python3 scripts/api_tap.py config`，核对 19 个 TAP 文件、195 次适配器导入和 24 份源文件摘要。

完整差分 `p2trimWrites` 首次在 `scripts/check_arborist_fix.py` 的 `Repair.validate` 中止。audit 与 reify 分别为 54,269,849 和 15,710,591 ns，外层为 69,911,630 ns，合计超出 68,810 ns。沿用原断言。在同一快照 CPU 68–71 单跑 `check_fix(npm)` 通过 334 组及另 7、21、12 组。保留失败日志，完整复跑单独记录。

### P2.15c CI 服务器与执行器

`workspaces/config/lib/definitions/definitions.js` 的 `user-agent.flatten` 用 URL.hostname 区分 github.com、ghe.com、其他主机与无主机。`scripts/check_exec_tty.py` 新增 45 种地址各配 5 种执行器，修复前 75/225 不同，修复后 506 组 ciInfo 与 773 组 ciAgent 对照通过。覆盖 Unicode 分隔符、空白、规范化、文件盘符、无主机路径、端口和方括号。全程只处理文本。`scripts/check_run.py` 另将 9 种地址配两种执行器传到临时项目中由 printf 打印最终变量，948 组 run 与生命周期对照通过。

`p11workspaceKit` 首轮在 `check_arborist_overlap.py` 调用的原计时断言失败，69,179,862 与 21,367,733 ns 之和超过 87,287,734 ns 共 3,259,861 ns。原快照 CPU 62–65 单跑 `check_overlap(npm)` 两种模式各 9 例通过，保留原断言和失败记录，完整套件独立复跑。

### P2.15d ci-info 规则组合

`scripts/ci_data.py` 只比较已固定的供应商表和许可证。`scripts/check_exec_tty.py` 按 `node_modules/ci-info/vendors.json` 的顺序组合任意两家环境，变量重叠时补反向覆盖，另测 CI=false。新增 1,379 组及相同数量的退出组合，累计 3,264 组 ciInfo 和 3,531 组 ciAgent 通过。`scripts/js/config-agent.cjs` 把 P2.15c 选入脚本的 9 种地址扩展到 4 组名称和标志、3 种执行器及 3 个入口。配置库直接对照 618 组、保护 3 组、集成 55 组通过。

### P11.14m 命令补全的长输入

`lib/commands/completion.js` 从光标前的文本中选择匹配当前词开头的最长后缀。`scripts/check_completion.py` 追加 120 组，覆盖 31、32、33、96、513、2048 宽度附近的周期、末端失配、首尾部分重合和 UTF-16 半对，普通与 Fish 两种输出。原套件及新用例共 3,913 组命令对照、另有 Bash 回调通过。`scripts/check_completion_fields.py` 的目录 96 组、归档 99 组和本地模拟源 386 组通过。Lean 单测对 0 到 6 单元的所有二元序列两两比较，另测完整匹配再输入、无效回退表的终止及 65,536 单元的边界。

### P11.14n 补全成本

`scripts/benchmark_completion.py` 与 `scripts/benchmark.py` 共享完整进程测量和输出校验流程。样本由 `scripts/check_completion.py` 统一提供。9 组基准命令默认比较退出、输出和文件，保留全部原有测试。复跑 `check_workloads` 的两种树查询、五个 ci 规模和无锁安装通过。三方九轮测量及共用用例后的另一次单轮复跑通过。

### P11.14o Shell 回调

使用 `python3 scripts/check_shell_completion.py` 在 Linux 上运行 80 组真实 Shell 对照。两套命令依次运行在内容相同的临时目录，PATH 中只有显式选择的 npm 包装器。比较回调注册、命令参数和光标、内部及外部退出码和输出、文件及编辑结果。Bash 检查原生和可记录参数的辅助函数。Zsh 5.9 通过 zpty 在私有终端输入 Tab 后读取缓冲区，未提交命令。compdef 固定传 0，compctl 通过等宽控制行独立读取位置值，保留多字节输入的位置差异。实测 `npm run π` 的 read -ln 给出 11，`npm run 测` 给出 13。Fish 3.6.1 无交互编辑器时 commandline -C 报错，专项用光标前的文本给出末端位置，使用自建的 COMP_FISH 适配函数及内置的 complete -C，未将它列为上游脚本。`scripts/check_completion.py` 与 `scripts/check_completion_fields.py` 复跑全部 4,503 组及原 Bash 检查和新增 32 组。

### P11.14p installed-deep.js

`scripts/check_completion.py` 的 `check_locale_trees` 覆盖 5 组名称、6 个命令和 6 种目录或选项组合。最初的探测缺少有效全局目录或末尾选项等待取值，双方都无输出。现在固定全局目录，相关选项置于命令前，检查 156 组有候选和 24 组过滤为空，并独立核对重音、数字与扩展字母的顺序。修复前有输出的 156 组均排序不同。修复后 180 组及原 528、285、162 组通过。支持默认 npm 英文排序的 Node 提供序号，接口只接收名称。ASCII 入口仍走纯 Lean。

### P11.14q 排序稳定性

`scripts/check_data.py` 的 `check_ascii_order` 对照固定导出的 `@isaacs/string-locale-compare` 英文比较器。比较原始下标，覆盖 95 个可打印 ASCII 字符的所有 9,025 个二元组合、所有二字符词的正序和逆序输入、重复项、作用域、路径、大小写与空串，累计 9,032 组。首次单测因新增局部变量遮盖命令列表而触发原有 124 项断言，重命名该变量后构建、测试及证明清单通过。

### P2.16a 配置变量分段

对照 `workspaces/config/lib/env-replace.js` 及其测试。新增 `scripts/check_data.py` 的 `check_interpolation`，逐项比较变量名访问次序与字符串。11,801 组覆盖不完整和相邻引用、转义与重复扫描边界。另复测配置库的 text、field、env 共 3,317 组直接调用及 32 组保护检查。

### P2.16b 从配置文件读取变量

对照 `workspaces/config/lib/index.js` 的 `#loadObject`、`loadEnv` 和 `lib/parse-field.js`。新增 `scripts/check_config_input.py` 的 `interpolation_cases`。3 种命令分别读取项目、用户和全局配置文件及环境变量，162 组文件与 39 组环境全部匹配退出、双流和文件系统。覆盖重名、可选缺失、空值、异常起始符、字面反斜杠、列表与数字。

### P2.16c 名称展开与环境导出

对应 `workspaces/config/lib/index.js` 的 `loadEnv`、`#loadObject` 及 `lib/set-envs.js`。`scripts/check_env_views.py` 对 tag、message、ca、fetch-retries、save-dev 和 expect-result-count 各构造 12 种别名与覆盖顺序，分别带和不带命令行选项。144 组检查配置对象、进程字符串和原始字段次序，连同原来的 3,283 组均通过。另有 144 次读取和 144 次运行固定的本地输出脚本，比较退出、双流及文件系统。

### P11.14r 包编辑顺序

对照 `lib/commands/pkg.js`、`test/lib/commands/pkg.js` 的 set、delete、workspaces 和 `node_modules/@npmcli/package-json/lib/update-dependencies.js`。新增 `scripts/check_pkg.py` 的 `dependency_order_cases`，覆盖标点、大小写、数字属性、非 BMP 字符、组合与分解形式、整组 JSON 写入、同名依赖和工作区。234 个初始差异均为清单字节，根目录 221 个、工作区 13 个。复测新增 288 组和原有编辑 101、查询 147、修复 59 组，退出、双流、权限和文件内容一致。

### P11.14s 保存排序和缺失添加项

对照 `workspaces/arborist/lib/arborist/reify.js` 的 saveIdealTree、updateNodes 及 package-json 的 update-dependencies。原有 488 组 API 对照后，首个新增用例复现组合和分解字符排序差异。修复后 552 组直接调用、16 组保护检查通过。新增 `scripts/check_save_order.py` 的本地 CLI 94 组，包含 36 组报错，逐字节比较双流和文件系统。忽略 peer 后缺失添加边的专门矩阵中，32 组修复前 10 组误写，修复后均一致。另复测原有 286 组可写安装及 253 组预览。

工作区分发快照第二轮全量对照在 `check_arborist_fix.py` 中失败。上游 JS 的 registry-198 计时为 277,521,416 + 95,726,540 ns，外层为 372,120,673 ns，超出 1,127,283 ns。同快照限 CPU 68–71 单独复跑 334 组，另有默认 VM 7 组、开关 21 组与编辑竞争 12 组，通过后重新排队。保留原全量断言与日志。

### P11.14t 锁文件与工作区顺序

核对 `workspaces/arborist/lib/shrinkwrap.js`、`json-stringify-nice`、`path-scurry` 和 glob。比较 `scripts/check_save_order.py` 中 93 组离线 CLI 的退出状态、双流和文件树，使用 `UV_THREADPOOL_SIZE=1`。最初 79 组文件有差异，涉及 73 个项目锁和 30 个隐藏锁，两个计数有重叠。引入递归键排序后剩 7 组规范等价工作区路径，修正目录枚举后全部匹配。直接锁文件写入 253 组含新增 72 组，比对警告、字节、权限及链接。

`scripts/check_workspace_patterns.py` 的首批 150 组同级目录 CLI 原有 96 组不符，仅调整字节顺序仍有 12 组涉及字面量与通配混用。按路径缓存中的暂存条目和首个等价拼写处理后，扩展至 430 组全部匹配。复测原有工作区数据 3,045 组与 CLI 372 组通过。文件系统为本机 Linux，未覆盖其他平台的目录规范化。

### P11.14u 去重后的无效强制边

[check_local_dedupe.py](../scripts/check_local_dedupe.py) 对照 Arborist 的 `node.js` 中 matches、canDedupe 和实际 buildIdealTree。四组目录名正反各一次，覆盖常规安装、仅锁和禁用保存。24 组均为 p0 有效，p1 至 p3 的 prod 依赖各自指向不同目录，去重后仍引用 p0 的目标。上游三条边均报告 INVALID，satisfies 返回假，实际安装退出 0。独立断言其双流、文件内容与权限、链接及锁。vnpm 拒绝 p1 的请求，退出 1 并返回 EINVALIDTREE，双流和完整文件树逐字节核验。保留原有有效性要求。该分歧与 P6 已知的相同摘要和不同版本案例分别检查。

### P11.14v Yarn 锁排序

按 `workspaces/arborist/lib/yarn-lock.js` 的 fromTree、addEntryFromNode、YarnLockEntry.toString 和 YarnLock.toString 追踪。四组路径正反各测，分别构造不同版本、反向版本及同一目标的多种路径。等价拼写下，版本和后续内容可以决定两个完整条目的相对次序。相同目标的请求等权时保留原相对次序。72 组 CLI 初始 54 组仅 yarn.lock 字节不同，修正后全部匹配。新增独立 actual 和 virtual 写锁各 24 组，逐组确认成功、写入及原始文件字节。未把 P11.14u 的 24 个差异计作匹配。

原有解析 1,356 组、树输出 1,110 组、API 直接调用 5,645 组及保护 8 组通过。重跑独立 Arborist CLI 382 组及日志差异 72 组、错误 17 组和写保护 12 组。本地目录安装 218 组和 42 步连续操作、linked 379 组和 78 步连续操作、回环安装 118 组通过。

### P11.14w 大清单

[check_pkg_scale.py](../scripts/check_pkg_scale.py) 对照 pkg.js 和 package-json 的 update-dependencies。反序写入 128 至 16,384 个名称，覆盖可打印 ASCII、组合和分解字符、可选依赖、peer 重合和混合组。14 组逐字节比较退出状态、空输出及文件树，另从已知声明计算每组的键次序和版本。单测还将 32,768 个名称正反遍历三次，检查保留顺序。

### P11.14x 声明交叠

对照 `node_modules/@npmcli/package-json/lib/update-dependencies.js`。原普通依赖和 peer 同时出现、更新后仍有 peer 值的键需要写回。按原 peer 顺序迭代，覆盖已有键时保持位置，已删除的可选重名项按插入顺序重建，整数键按数值排列。新增 288 组 CLI 和 96 组 API 在改动前后全部通过。重跑 14 组大清单，原有 pkg 595 组，安装清单 94 组，保存 API 共 648 组和 16 组保护检查，可写安装 286 组、预览 253 组、项目锁 93 组和 Yarn 72 组。

配置文件形状快照的全量差分中，`check_arborist_fix.py` 的上游 JS 默认 VM registry-3 计时为 52,476,949 + 26,579,543 ns，超过外层 77,936,071 ns。限 CPU 68–71 专项复跑在 registry-295 的 JS 计时 8,927,815 + 9,030,523 ns，超过外层 17,851,509 ns。限 CPU 60–63 再跑通过全部 334 组、默认 VM 7 组、开关 21 组及编辑竞争 12 组。配置来源快照在 `check_arborist_repair_errors.py` 的 JS registry-125 复现 162,641,361 + 154,121,600 ns 超过 314,706,792 ns。限 CPU 68–71 复跑 224 组、立即返回 24 组、普通 24 组及脚本失败 27 组通过。两套全量差分均保留断言重新排队。

### P11.14y 规模复核

[规模基准](../scripts/benchmark_pkg.py) 复用原有测量顺序和隔离驱动。写入命令要求成功并且两个输出流均为空，逐轮对照全部文件及权限。额外检查每组的键次序和版本。核对三个程序的轮换顺序、预热标记、使用量和 420 份保存结果，数据见[性能记录](PERFORMANCE.md#p1114y-大清单编辑)。

### P2.16d 多入口脚本环境

对照 `workspaces/config/lib/definitions/definitions.js` 的 buildOmitList、`lib/set-envs.js` 和根项目的 install、ci、install-test、install-ci-test、version 及 run。76 种配置乘 8 个入口，含显式选中工作区、根与工作区全部选中及工作区子目录隐式选择。夹具只用 shell 内建 printf 记录九个指定变量，双换行的配置值原样保留，字段以 NUL 分隔。608 组比对状态、双流及文件树，并独立检查事件顺序、命令、项目与环境。208 组 production、各 192 组 development 与 test、各 8 组空值和未设置。原有 P2.7b 套件保留。

CLI 配置名快照的全量差分在上游 JS 默认 VM 的 registry-1 失败。audit 与 reify 两项分别 152,681,691 和 45,833,837 ns，外层 196,844,708 ns。限 CPU 60–63 复测原快照 334 组、默认 VM 7 组、开关 21 组及编辑竞争 12 组通过，保留断言与两次日志后重排完整差分。

### P2.16e 脚本解释器直接读取环境

参见 `test/lib/commands/run.js` 的 `non-default env script` 以及 `@npmcli/run-script/lib/{package-envs,make-spawn-args,set-path}.js`。shell 会重排键并可能丢弃无效标识符。固定参考导出下，最初的临时解释器因缩进出错而退出，未计为通过。修正后 26 组直接读取在改动前均取值相等、顺序不同，改动后全部匹配。常规 shell 与 Bash 原先的 52 组已匹配。

新增 `scripts/check_package_environment.py`，18 种包 × 三个事件 × 三种解释器。临时项目自带只输出选定键的程序，直连用 `--script-shell=./reader`，另外两种用默认 shell 和 Bash。比较原始流、退出码和文件快照，独立检查成功启动、事件数据、排除无关字段和键唯一性。162 组通过。包括数组索引和下划线冲突、非标识符键、继承值、空串、数字键、不同 PATH 拼写和同一列表里的重复目录。

P11 工作区发行快照的再次全量复测在 `scripts/check_arborist_labels.py` 的 `registry-61/js` 保留原计时断言失败。上游的 124587026 + 42304579 超过 164712755 纳秒，共 2178850 纳秒。相同树上 `taskset --cpu-list 60-63` 单独复测 `check_labels` 通过，含 141 直接、51 并发、48 预览保存、6 默认 VM、18 拒绝，原失败与重跑分开保存。

### P2.16f 包字段和调用方覆盖

在 `scripts/check_package_environment.py` 的 `check_package_boundaries` 中增加 4 种 NODE_ENV 初态、3 种 omit/include 选择、2 种 node-gyp 和两种同名赋值顺序，共 48 组。检查退出码、原始流、文件快照，并独立断言最终包路径、配置前缀、脚本命令、PATH、生产环境和覆盖值。初版临时预期把 `--node-gyp=custom` 当普通字符串。上游 `@npmcli/config/lib/definitions/definitions.js` 定义其类型为路径，`parse-field.js` 调用 resolve，实测双方也都解析相对路径。现按项目目录断言完整绝对路径，两端原始比较保持不变。48 + 162 + 608 组复核通过。

### P2.16g set-envs 与命令初始化

核对 `workspaces/config/lib/index.js` 的 loadDefaults、`lib/set-envs.js`（同工作区）和 npm 的 `lib/npm.js`。npm-version 动态加到默认层，定义表中没有该项。未继承该键时，其首次写入早于前缀、EDITOR 和 node-gyp，后续直接赋值不移动位置。普通对象和进程字符串两种视图各加 Object.keys 列表，3,427 组全部匹配。此前 6 组 CLI 全部键集合相同而顺序相异，调整后顺序均匹配。扩展 192 组项目探针键序均匹配，40 组另有用户代理值不一致，保留待解决。

### P2.16h 用户代理来源与启动程序

复核 `workspaces/config/test/definitions/definitions.js` 的 `user-agent`、`workspaces`、`workspaces derived`，以及配置库的 flat getter。仅继承 `npm_config_npm_version=older` 时，脚本仍读出 older，而默认用户代理中保留安装版本。工作区开关即使为 false 也会触发刷新。

`scripts/check_export_order.py` 交叉六种版本来源、六种模板来源和四种工作区模式，144 组 CLI 匹配并额外断言来源。另有 192 组命令、配置文件、继承值与参数的组合，原始流保留于 `.lake/build/lifecycle-raw/ordered-*`。仅启动程序身份不同，逐端检查 npm 的 `bin/npm-cli.js` 和 vnpm 的 `bin/vnpm`，要求完整 JSON 键值对各仅一次，按精确键值替换后比较其余全部字节。退出码、stderr 和文件树不变。修正前有 40 组代理值不同，修正后 192 组全部匹配。

额外保留四次较早快照的失败。嵌套 INI 快照的 `check_labels` 在 preview/registry-26/js 计时超过 567358 ns，固定 CPU 60–63 复跑通过。环境视图快照的 `check_fix` 在 registry-48/js 超过 2800693 ns，固定 CPU 68–71 复跑通过。配置键大小写快照的 `libnpmexec/test/registry.js` 在 30122.928 ms 超时，CPU 24–39 复测 30420.625 ms 超时，CPU 48–95 原 11 个工作区、118 个测试文件全部通过。依赖键索引快照的 `scripts/js/pack-file.cjs` 在非串行 rejectedStream 的 npm 参考端录得 4 条 TAR_ENTRY_ERROR 延迟日志，`pool.jsonl` 第 71 行，原检查要求为空。CPU 62–65 的 `check_pack_file` 原样复测通过，覆盖 128 份空闲状态记录。专项复测和全量重跑分开记账。

### P11 临时根目录预检

没有清单的测试项目会向上查找项目根。固定版本的 `workspaces/config/lib/index.js#loadLocalPrefix` 查找 `package.json` 或 `node_modules`，也会读取祖先清单中的工作区声明。把临时目录放在本仓库的 `.lake/` 下时，一次空项目的交互式 `init` 探测将上层仓库识别为项目根，改写根清单并生成工作区、锁文件和链接。已撤回该段清单变化，隔离本次生成的文件，并核实相关路径无未提交变化。原版源码目录未被改写。

[临时根检查](../scripts/reference.py)按 `TMPDIR`、`TEMP`、`TMP` 顺序检查首个显式变量，核对 Python 实际选择，拒绝无效路径、链接、含 `..` 的路径以及自动回落。未设置时检查 `tempfile.gettempdir()`。临时根及全部祖先应位于项目以外，不得有 `package.json`、`node_modules`、`.npmrc`、非空 `.git` 目录、同名文件或链接，悬空链接也会阻断。允许真实且空的 `.git` 占位目录，临时根自身不能选为该目录。检查不递归进入有意创建的测试项目。导出固定版本前再次检查公共临时根，并拒绝解析后位于原版源码树内的目标。若独立实验用 `TemporaryDirectory(dir=...)` 覆盖公共临时根，应先对传入的目录调用 `check_temp_root(directory)`。检查依赖运行期间路径不被并发替换。

在仓库根执行以下命令可复查[单测](../scripts/test_reference.py)。第二条仅触发预检，预期报告仓库中的项目标记并以非零状态退出。若默认临时根已有项目标记，请先把 `TMPDIR` 设为项目之外可写的独立绝对路径。

```sh
python3 scripts/test_reference.py
TMPDIR="$PWD/.lake" PYTHONPATH=scripts python3 -B -c 'from reference import check_temp_root; check_temp_root()'
```

本机在同一临时路径分别不设和设置空 `.git` 祖先，再在已有空 `/tmp/.git` 的环境中核对。每种情形各测空项目和成员目录的 `prefix`、两种输出格式的 `pkg get name --workspaces`、禁用脚本的本地 `pack --dry-run`。三组共 15 对进程的退出状态、双流和文件树相符。打包缓存沿用[原始记录与时间核验](../scripts/check_fetch.py)。测试子目录中的 Git 未识别到仓库，原有空目录仍为空。这项结果只适用于空目录位于测试项目上层的场景。

使用 [完整上游副本](../scripts/upstream.py)时，在复制开发依赖之前还会检查显式传入的目录。源码冒烟、工作区 TAP 和发行验证先检查公共临时根，再创建副本。[离线打包](../scripts/package_release.py)把文档构建、开发依赖和包内容放在项目之外。只有待校验的归档暂存于 `.lake/dist` 下，以便在同一文件系统中用硬链接发布校验后的文件。

### P11 B2 · 写回依赖名与目录并发

第一轮工作区差分在 [Arborist 清单保存](../workspaces/arb-reify-save.cjs) 的 `orderedManifest` 非 ASCII 路径上未达到覆盖率要求。新增[真实写盘测试](../scripts/js/tap-arb-reify-save.cjs)用两个依赖组、相反次序的等价重音写法和不同排序位次检查完整字节，同时验证小数、缩进和 CRLF。复测覆盖率达到原要求，但 [目录并发核对](../scripts/api_arb_tap.py)在 7,776 次创建尝试里未观察到任何重叠，按原断言失败。

[测试端适配](../scripts/js/arb-tap-mocks.cjs)在记录创建请求后等待一次事件循环，让同批次路径检查可以并发到达。原始 mock 接收原来的参数，每个请求仍调用真实的原始实现。保留请求序号、持有者、设备与 inode、唯一创建者、每个 `EEXIST`、其他错误和零竞争失败的全部检查。

在独立回环中运行 `python3 scripts/api_arb_tap.py`，60 份原测与 163 份补充测试通过。候选进程记录 10,467 次建目录请求、2,691 次实际竞争和 2 次指定故障。竞争次数由调度决定。四项覆盖率均为 100%，独立的适配器检查核对 217 个文件的 20,492 项计数，另行复跑 4 份消费端文件。上游原测、快照、覆盖门槛与产品代码在本次测试修正中均未改变。
