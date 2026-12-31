# P11 B4 · Git 包来源与离线检出

本文只讨论 Git 依赖。发布版本时的提交和标签另见 [check_git.py](../scripts/check_git.py)。基线为 npm `7acc37758c66bd6c7fb04d80e21b61c2e886a71a`，由 [reference.py](../scripts/reference.py) 从 Git 对象导出。

## 哪些来源可以读取

[规格解析](../Vnpm/Package/Spec/Git.lean)识别来源和保存形式。[来源策略](../Vnpm/Registry/SourcePolicy.lean)在读取前检查 `allow-git`，默认 `none` 返回 `EALLOWGIT`，`root` 只允许根请求，`all` 仍要经过协议、路径和离线检查。首次选择包时的公开 `_resolved`、后续的传输地址和脚本授权身份可能不同。

| 来源 | 实现路径 | 限制与离线行为 |
| --- | --- | --- |
| 显式 `git+file:///绝对路径` | [localRepo](../Vnpm/Package/GitSource.lean) 解码路径，[readStore](../Vnpm/Runtime/GitSource.lean) 读取普通或裸 Git 对象库 | 可配合 `--offline`，仓库和提交须已在本地。拒绝带主机名、查询、解码后双斜杠开头或含 NUL 的路径。普通 `file:` 包规格走本地文件或目录逻辑 |
| 显式 `git://`、`git+http://`、`git+https://` | [GitRemote.repositoryRoute](../Vnpm/Package/GitRemote.lean) 和 [GitRemote.withStore](../Vnpm/Runtime/GitRemote.lean) | 只接受受限的 ASCII 端点。禁用用户信息、查询、百分号编码的远程路径、客户端跳转和交互。离线直接返回 `ENOTCACHED` |
| GitHub、Gist、GitLab、Bitbucket、SourceHut 的受支持托管写法 | [GitHosted](../Vnpm/Package/GitHosted.lean) 转成公开 HTTPS。固定完整提交时可先尝试[提供商归档](../Vnpm/Archive/GitArchive.lean) | 保存地址可能带 `git+ssh`，传输仍为 HTTPS。[归档请求](../Vnpm/Runtime/GitArchive.lean) 使用 HTTP 缓存策略，离线缺失时不联网。部分 HTTP 或归档错误可回退到受同一离线策略限制的 Git 对象读取 |
| 自建仓库的显式 `git+ssh://` 及 scp 相对路径写法 | [地址选择](../Vnpm/Package/GitRemote.lean)、[对象传输](../Vnpm/Runtime/GitRemote.lean) | 仅使用已登记主机和本机代理，离线返回 `ENOTCACHED`。见下节 |
| 私有托管平台、`git+ftp`、`git+rsync` | 部分写法可被解析或序列化 | 缺少受支持的传输路由时返回 `ENOTSUP`。未实现托管平台私有账户回退、密码登录或 SSH 配置文件指令 |

系统 Git 的执行、对象一致性、TLS 库、系统 CA 或 `cafile` 都属于外部信任边界。HTTPS Git 传输始终校验证书。明文 HTTP 和 Git 协议不提供服务器身份保证。相关选项和隔离参数可在 [GitRemote](../Vnpm/Runtime/GitRemote.lean) 直接核对。

## 通过 SSH 读取自建仓库

适用于自建主机，例如 `git+ssh://git@packages.example:2222/org/project.git#main`。冒号后接非数字目录的写法 `git+ssh://git@packages.example:org/project.git` 采用 scp 相对路径。主机、端口和登录名均参与子模块同源判断，子模块不允许切换 URI 与 scp 写法。托管平台的固定映射仍按上表选择 HTTPS。

- 先用可信渠道核对并登记主机密钥。系统 OpenSSH 读 `$HOME/.ssh/known_hosts`，非默认端口的主机项形如 `[packages.example]:2222`。需要绝对路径的 `HOME` 和已加载身份的 `SSH_AUTH_SOCK`。只为已信任的仓库设置适用的 `allow-git`。
- 传输进程使用固定的 `/usr/bin/ssh` 参数，禁用交互、转发、更新主机记录和密钥文件加载。它忽略用户 Git 与 SSH 命令配置，不接受地址里的密码。缺少代理或主机密钥不匹配会返回 `EGIT`。调用者仍须信任 Git、OpenSSH、代理和主机记录。
- [回环检查](../scripts/check_git_ssh.py)用一次性的本地代理、密钥与仓库验证 CLI、打包库和 Arborist 的清单读取。[接收端](../scripts/git_ssh_fixture.c)用 libssh 处理传入的单个本机连接，仅接受测试公钥和两个固定的只读请求。没有系统登录或公网访问。连接测试使用带端口的 URI，scp 写法仅核对解析和子模块选择。

## 安装 Git 子包

以仓库里的 `sub/package.json` 为例，安装时须按项目策略允许该 Git 来源。

| 地址末尾 | 选择和锁定 |
| --- | --- |
| `#path:sub` | 默认兼容 npm 12.2.3。查到子包的名字和版本后，公开地址可能丢失目录，最终把根包写进子包的安装位置。不能据此确认已安装子包 |
| `#HEAD::path:sub` | vnpm 首次解析仓库的 HEAD，把提交号和目录一起写进锁文件。分支、标签、相对引用、短提交号和 `#semver:^1::path:sub` 同样保留目录 |
| `#<完整提交号>::path:sub` | 用实际的 40 或 64 位小写十六进制提交号替换占位符。需要固定版本或与 npm 12.2.3 共用时推荐这种写法 |

[安装解析](../Vnpm/Runtime/Manifests.lean)对显式引用沿用检出时已选定的提交和目录。原版通过分支等引用安装时可能丢失目录，vnpm 在此有意保留它。此规则不改变 `view` 或 `pack` 的公开地址处理。旧锁中的 `resolved` 如果缺失显式请求的目录，请先运行 `vnpm install` 刷新，再运行 `vnpm ci`。

[安装差分](../scripts/check_git_install.py)分别保存原请求和原版完整提交号对照。核对本地 `install`、`ci` 以及 Git、HTTP、HTTPS 回环安装的退出状态、输出、实际文件和两份锁。临时克隆残留单列，未计入完全一致的结果。

### 已有锁的处理

- [依赖有效性](../Vnpm/Graph/Validity.lean)同时检查仓库、[安装目录和已知提交号](../Vnpm/Package/GitIdentity.lean)。有项目锁且原请求仍匹配时保留锁定的提交。只剩隐藏锁时，不能由提交号推断先前的分支或标签，显式符号引用需要重新解析，来源须可访问。省略引用的写法仍沿用上面的默认行为。
- [普通安装](../Vnpm/Runtime/SaveInstall.lean)更新实际内容后再刷新隐藏锁。`--package-lock-only` 遇到不同的 Git 提交或目录时保留原隐藏锁。缺少有效隐藏锁时，[目录扫描](../Vnpm/Graph/Actual.lean)不会从项目锁推断已经安装了目标提交，必要时会重新检出。
- [ci](../Vnpm/Install/Ci.lean)在清理前比较锁定树与目标树。版本相同但 Git 来源改变也会报 `EUSAGE`。原版可能接受这种旧锁。[连续安装检查](../scripts/check_git_locked.py)分别记录上游结果、失败前后的项目文件和按完整提交号生成的独立对照。此检查依赖锁文件中记录的来源，不能据此断言任意已修改的工作树与提交逐字节相同。

## 本地检出和授权边界

- [GitSource](../Vnpm/Runtime/GitSource.lean) 以 `/usr/bin/git` 读取引用、提交、树和批量对象，禁用钩子、替换对象、懒抓取和继承的 Git 环境。支持默认引用、分支、标签、完整或短提交号、部分相对引用和 `#semver:范围`。完整 ID 只接受 40 或 64 位小写十六进制，解析提交后再核对。原工作树的未提交修改不参与打包。
- 首次查询时，`#path:apps/pkg` 和 `#引用::path:apps/pkg` 从提交树选择子包。前后斜杠只相对于仓库树。普通本地 CLI 在 `--ignore-scripts` 下还允许 `.` 和中间的空段，例如 `#path:./apps//pkg/.`。只移除这两类段，拒绝任意 `..` 段、大小写变体的 `.git`、反斜杠、冒号和 NUL。该检查针对解析后的路径，规格解析器仍按 npm 规则截取属性值。
- [lookupFolder](../Vnpm/Package/GitSource.lean) 与 [GitScope.grant](../Vnpm/Lifecycle/GitScope.lean) 分开。允许脚本时、远程来源和 [PackGit API](../Vnpm/Api/PackGit.lean) 均保留严格的 `folder`。授权使用原目录拼写，禁止将 `./sub`、`sub/.` 等别名变成新的脚本许可。即使公开解析结果丢失目录，授权仍保留选择的目录。[GitPrepare](../Vnpm/Lifecycle/GitPrepare.lean) 另行检查忽略脚本、许可、递归和循环。
- [GitTree](../Vnpm/Archive/GitTree.lean) 忽略符号链接。[属性处理](../Vnpm/Archive/GitAttributes.lean) 用临时仓库里的规则查询 `text`、`crlf`、`eol`、`ident`、`working-tree-encoding`，支持[部分编码](../Vnpm/Archive/GitEncoding.lean)。不执行任意外部检出过滤器。
- [子模块](../Vnpm/Package/GitModule.lean) 依照同一提交内的 `.gitmodules` 和 gitlink 固定 ID，禁用配置 include。本地子模块限于初始仓库父目录内且该父目录不得是文件系统根，远程模块限制同源。最多 12 层、128 个模块，单个模块配置上限 1 MiB，批量对象等共用 512 MiB 额度。额度不限制远程镜像和引用列表大小。

## 本轮可复核的证据

[独立差分](../scripts/check_git_checkout_matrix.py) 对应固定上游 `test/lib/commands/view.js` 的 `package from git`。路径值由 `node_modules/npm-package-arg/lib/npa.js` 的 `setGitAttrs` 加上前导斜杠，`node_modules/pacote/lib/git.js` 的 `#clone` 将它接到临时检出目录。测试使用新建的无脚本本地仓库，保留两个提交和第三个未提交版本，不读取真实远程。

```sh
lake build vnpm Vnpm.Proofs.GitSource Vnpm.Proofs.GitScope Tests.GitSource Tests.GitPrepare
bash scripts/loopback.sh python3 -B scripts/check_git_checkout_matrix.py
```

脚本默认使用 `.lake/build/bin/vnpm`，可用 `--binary 路径` 指定另一份独立构建。需要支持用户和网络命名空间以及 Landlock TCP 限制的 Linux 环境。每次均新导出固定 npm，使用 [pair](../scripts/check_git_source.py) 隔离项目、HOME、prefix、配置与缓存，限制 Git 仅用文件协议、进程禁止 TCP，显式传入 `--offline --ignore-scripts`。

| 对照 | 本轮结果 |
| --- | --- |
| 默认引用、主分支、旧标签、版本范围、完整提交号、短提交号，各 14 种路径 | 84 对成功。逐字节核对退出状态、双流和临时目录快照，另断言 `name`、`version`、`_from`、`_resolved` 的预期 JSON。只有完整提交号保留原带目录的 `_resolved` |
| `--allow-git=none`，分别选择 `.` 和 `apps/./pkg` | 2 对拒绝均为 `EALLOWGIT`，双流、状态和文件树一致 |
| 修复前后的回归判据 | 修复前的 `a1Vnpm` 在 8 种别名 × 6 种引用中均报 `EGIT`，同时缺少 3 个缓存目录或文件。修复后独立构建与固定 npm 共 86/86 对一致。两次均核对源仓库和未提交工作树快照 |

[GitSource 证明](../Vnpm/Proofs/GitSource.lean)中的 `strict_lookup`、`retained_scope`、`local_checkout`、`checkout_component` 和 `checkout_roundtrip` 分别约束严格模式、既有授权地址、本地选择成功条件、输入组件和拼接后再拆分的结果。五项 `#print axioms` 均只有 `propext`、`Classical.choice`、`Quot.sound`。[GitSource](../Tests/GitSource.lean) 与 [GitPrepare](../Tests/GitPrepare.lean) 单测已在隔离副本运行。上述证据不覆盖外部 Git 自身或所有命令。

## 完整提交号与同名引用

[复杂引用差分](../scripts/check_git_refs.py)覆盖两类不同的重名。可以直接在导出基线上复核。

```sh
lake build vnpm dataProbe
bash scripts/loopback.sh python3 -B scripts/check_git_refs.py
```

1. `node_modules/pacote/lib/git.js` 将 40 至 64 位小写十六进制的直接请求视为提交声明。上游 `@npmcli/git/lib/clone.js` 先查引用表里的同名分支和标签，`pacote` 再核对返回的提交。vnpm 在[本地对象读取](../Vnpm/Runtime/GitSource.lean)中用 `for-each-ref` 查询这两个名称，优先选完全同名的标签，按提交解析带注标签。校验成功才读取树，未找到同名引用时仍按原提交读取。中间长度的字符串可以触发声明校验，实际对象 ID 仍只接受 40 或 64 位。
2. 普通同名分支和标签也可能引发另一种差异。上游 `lines-to-revs.js` 的短名表保留后登记的标签，`clone.js` 用 `git clone -b` 检出同名分支却返回标签所指的提交号。原有 10 组用例还包括完整提交号经反向索引选到这种重名的情况。vnpm 继续读取固定提交，逐个对照双方各自的对象内容和公开解析结果，保留差异。

在无脚本离线仓库新增 44 对实测，分别检查根包、子包、带注标签、全限定名、相似短名、版本范围和长度边界。修复前有 14 对差异，10 对意外成功、4 对误报普通引用缺失。修复后 28 对成功和 16 对 `EGITCHECKOUT` 拒绝均逐字节一致。原有 768 组名字查询和 768 组版本目录一致，另 98 对 CLI 完全一致，前述 10 对仍单独断言。以上实测使用 40 位对象 ID 的仓库，64 位名字用作边界输入。

[新增证明](../Vnpm/Proofs/GitSource.lean)中，`declared_commit` 和 `literal_declared` 约束声明格式与已有完整 ID 的关系，`exact_ref` 约束精确匹配及优先级，`confirmed_commit` 和 `declared_mismatch` 约束允许读取的提交及冲突诊断。五项 `#print axioms` 结果只含标准三项。

## 其他已有入口与未解决项

以下各入口独立记录检查范围和已知差异。

| 入口 | 可复核的内容与缺口 |
| --- | --- |
| [本地来源](../scripts/check_git_source.py) | 部分上游命令退出时可能残留临时克隆，按完整差集单列 |
| [远程 Git](../scripts/check_git_remote.py)、[托管归档](../scripts/check_git_hosted.py) | 使用受控服务核对传输阶段、缓存、错误及回退。原 npm 在部分离线场景仍尝试 Git 连接，vnpm 拒绝。上游尝试 SSH 回退的情况另计 |
| [子模块](../scripts/check_git_modules.py)、[属性](../scripts/check_git_attributes.py)、[编码](../scripts/check_git_pages.py)、[bin](../scripts/check_git_bins.py)、[准备流程](../scripts/check_git_prepare.py) | 核对固定子提交、检出字节与打包、目录型 bin、脚本准备。未覆盖全部编码、任意外部过滤器和复杂工作树布局 |
| [API](../scripts/check_api_git.py)、[打包](../scripts/check_api_pack_git.py)、[托管](../scripts/check_api_git_hosted.py)、[准备](../scripts/check_api_git_prepare.py) | API 有独立的来源准入和身份复核，不能从本轮 CLI 的 `view` 结果推断其兼容性 |

## 远程 Git 读取失败与缓存

[重试策略](../Vnpm/Package/GitRetry.lean)对应固定上游 `@npmcli/git/lib/{make-error,errors,spawn}.js` 和 `@gar/promise-retry`。CLI 的 `fetch-retries`、`fetch-retry-factor`、`fetch-retry-mintimeout`、`fetch-retry-maxtimeout` 决定等待序列。取排好序的前两个延迟，每次查询或克隆最多尝试三次。成功、未识别的错误及外层 `fetch-timeout` 超时直接结束。进程计时、浮点运算和操作系统调度属于外部边界。

[执行循环证明](../Vnpm/Proofs/GitRetry.lean)在任意读取结果序列上刻画实际循环的停止位置、最后一次返回值和尝试次数上限。[回环对照](../scripts/check_git_retry.py)在发现仓库、列出引用和取对象时分别注入失败，检查 20 组 `view`、`install` 和 `pack` 的请求阶段、输出、退出码与文件。安装另查实际版本和两份锁中的固定提交。临时克隆清理按原有差集检查，另对等待清理的上游进程做完整比较。

[远程引用缓存](../Vnpm/Package/GitRemote.lean)在成功读取后开始计时。单个客户端最多保留 100 个 URL，命中移到首位，[证明](../Vnpm/Proofs/GitRemote.lean)覆盖容量和移位后任意时刻的有效性。vnpm 的整数毫秒检查在 300,000 毫秒时失效，上游高精度计时使用严格大于。两者都不延长命中项的寿命。

仍有边界。外层超时由 `/usr/bin/timeout` 返回 `ETIMEDOUT`。克隆最终失败时保留实际裸库参数，上游使用随机工作树。私有托管平台、SSH 配置与代理转发、部分归档回退和脚本授权仍有差异。

## Git 打包库的重试

[打包库](../Vnpm/Api/PackGitRetry.lean)区分四个顶层 `fetchRetry*` 数值选项、`retry` 对象和有序延迟数组。显式 `retries: 0` 停止重试，顶层 `fetchRetries: 0` 则按上游的布尔回退取 2。单次查询或克隆失败后检查 `maxRetryTime`，`forever` 可复用末次延迟，仍受 Git 连接错误的三次尝试上限约束。[执行证明](../Vnpm/Proofs/ApiGitRetry.lean)将任意合法计划与共用的重试循环、错误对象给出的上限关联起来，不对外部进程、时钟精度或网络作保证。

[库差分](../scripts/check_api_git_retry.py)使用私有回环 Git 后端。21 组查询比较返回值或错误对象、日志、文件与每次请求，另查两次克隆恢复及一次后续克隆耗尽。克隆错误和日志保留实际仓库参数，两端不同。重试事件在对应 Lean 调用返回后按原顺序转发。未实现随机等待扰动、任意 JS 对象的数值强制转换或计时器的 `unref` 行为。

## libnpmexec 的远程 Git 安装

调用方传入自建仓库的 Git、HTTP、HTTPS 或 SSH 地址后，[选包](../workspaces/diff-fetch.cjs)保留读取清单时的提交和克隆参数。只有对应的清单对象能提供这份记录。用户接受安装后，[缓存事务](../Vnpm/Api/ExecJob.lean)核对原始请求、加入缓存的来源、目标仓库和完整提交。安装时继续检查离线和 `allow-git` 设置。独立的 `exec.ideal` 调用和缓存里其他包的地址不能借用该记录。公开托管平台的归档读取仍走既有的路径。

[读取对象](../Vnpm/Runtime/GitSource.lean)时，克隆可以使用先前发现的分支或标签，最终用提交号核对实际对象。调用方的 SSH 代理路径只交给指定的 SSH 读取，控制消息中的路径不会导出为安装脚本的环境变量。不把注册表请求头、密钥或回调传给 Git。这里只讨论受信的本机调用进程，不能用这种隔离运行不受信的程序。

[回环用例](../scripts/check_api_exec_git.py)比较每个请求、进程输出、入口参数、安装目录和两份锁。分支在确认前移动时，原版可能把新程序装到旧提交号下。vnpm 使用选包时的提交，取不到该对象则失败。显式指定引用的子包按[安装规则](#安装-git-子包)处理。`#path:sub` 仍安装根包。请使用 `#HEAD::path:sub` 或 `#<完整提交号>::path:sub`。

## npm exec 和 npx 的 Git 命令

[命令行](../Vnpm/Runtime/Exec.lean)也会保留读取清单时的提交，涵盖 `git+file` 和上面的四种网络传输。命令行收到的公开地址和执行库内部的清单地址可能不同。[来源核对](../Vnpm/Exec/Git.lean)按各自的规则验证地址，再根据原请求恢复安装目录。缓存键和 `_npx` 包列表仍使用原请求。仅对当前缺失且要安装的命令使用该提交，其他工作区读过的清单不影响本次安装。

[命令行对照](../scripts/check_exec_git.py)检查 npm 和 npx 两个入口的参数、进程、请求、安装文件和锁。显式 `#HEAD::path:sub` 采用子包，仅写 `#path:sub` 与原版一样可能执行根包。需要跨实现固定子包时请使用完整提交号和 `::path:sub`。

### 本地对象库

`libnpmexec` 在离线读取 `git+file` 清单时也固定提交。对象库记录必须同时给出原请求、清单地址和空的传输参数。网络传输不能借用本地记录，本地读取也不会继承 SSH 代理、证书或重试配置。[本地对照](../scripts/check_api_exec_git.py)在选包后的安装提示处移动夹具分支，分别核对命令参数与 `packages` 两种调用写出的锁和执行的程序。

## 字段补全与克隆深度

`npm completion` 对 `view` 的字段补全先应用来源配置，再读 Git 清单。它不会安装依赖或运行准备脚本。补全命令行可以进一步要求离线，不能解除当前会话的离线限制。原版即使收到 `--offline` 也可能继续请求 Git 服务。vnpm 在这时只允许本地 Git 数据，不会创建远程检出的缓存。Git 清单的公开摘要为 `null`，按原版字段遍历规则，测试中的这些请求最终都没有候选。[五种传输的对照](../scripts/check_completion_fields.py)分别核对候选、诊断、文件和请求。

`view`、字段补全和执行命令共享[默认浅克隆主机表](../Vnpm/Package/GitRemote.lean)。在传输目标匹配且已知引用允许浅克隆时只取一层历史。固定提交、分支、托管归档与回退分别走既有的引用选择规则。[托管服务对照](../scripts/check_git_hosted.py)核对具体请求。
