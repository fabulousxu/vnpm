# 平台与发行验收

当前私有包面向 **Linux/glibc**。已记录的真实安装与迁移结果来自 x64，arm64 只有打包架构映射。macOS 和 Windows 都还需要原生实现与实机验收。下表用于 [C1–C3](P11-PLAN.md) 排期，所有数字都只计上游定义。

## 复核入口

在 vnpm 根目录运行。前两条只读固定 Git 对象和本文，第三条还需要当前机器已完成 `lake build`。最后一条使用内存中的变更副本检查错误路径。

```sh
python3 scripts/check_platform_matrix.py
python3 scripts/check_platform_matrix.py --json
python3 scripts/check_platform_matrix.py --local
python3 scripts/test_platform_matrix.py
```

[检查器](../scripts/check_platform_matrix.py)从 [固定提交](../scripts/reference.py) 读取根清单、工作区清单、`.github/workflows/ci*.yml` 和 `test/bin/windows-shims.js`。不启动任何 npm、CI 作业或发布。它只识别本版 template-oss 的矩阵写法，复核作业列表、条件、运行器与 shell、Node 选择、排除项、测试命令及 Windows 运行环境。未知矩阵、缺失对象、重复或错配均报错。更新基线时须人工审核模板变化，`--write` 只更新下表。

## 根与工作区

<!-- matrix -->
固定上游 `7acc37758c66bd6c7fb04d80e21b61c2e886a71a`。下列 `test` 任务按运行器列出启用和排除的组合数。

| 包 | 工作流 | Linux | macOS | Windows | 排除 macOS Intel |
| --- | --- | ---: | ---: | ---: | ---: |
| `npm` | `ci.yml` | 6 | 6 | 6 | 6 |
| `@npmcli/docs` | `ci-npmcli-docs.yml` | 1 | 1 | 1 | 1 |
| `@npmcli/smoke-tests` | `ci-npmcli-smoke-tests.yml` | 6 | 6 | 6 | 6 |
| `@npmcli/mock-globals` | `ci-npmcli-mock-globals.yml` | 6 | 6 | 6 | 6 |
| `@npmcli/mock-registry` | `ci-npmcli-mock-registry.yml` | 6 | 6 | 6 | 6 |
| `@npmcli/arborist` | `ci-npmcli-arborist.yml` | 6 | 6 | 6 | 6 |
| `@npmcli/config` | `ci-npmcli-config.yml` | 6 | 6 | 6 | 6 |
| `libnpmaccess` | `ci-libnpmaccess.yml` | 6 | 6 | 6 | 6 |
| `libnpmdiff` | `ci-libnpmdiff.yml` | 6 | 6 | 6 | 6 |
| `libnpmexec` | `ci-libnpmexec.yml` | 6 | 6 | 6 | 6 |
| `libnpmfund` | `ci-libnpmfund.yml` | 6 | 6 | 6 | 6 |
| `libnpmorg` | `ci-libnpmorg.yml` | 6 | 6 | 6 | 6 |
| `libnpmpack` | `ci-libnpmpack.yml` | 6 | 6 | 6 | 6 |
| `libnpmpublish` | `ci-libnpmpublish.yml` | 6 | 6 | 6 | 6 |
| `libnpmsearch` | `ci-libnpmsearch.yml` | 6 | 6 | 6 | 6 |
| `libnpmteam` | `ci-libnpmteam.yml` | 6 | 6 | 6 | 6 |
| `libnpmversion` | `ci-libnpmversion.yml` | 6 | 6 | 6 | 6 |
<!-- /matrix -->

根 18 项。工作区中 15 个各 18 项，文档工作区只有 3 项。两类共 291 项，另有 97 项排除。下列矩阵均以运行器标签计数，`macos-latest` 实际架构和 `.x` 最终解析出的版本要在运行后记录。

- 全部清单的 `engines.node` 为 `^22.22.2 || ^24.15.0 || >=26.0.0`。常规矩阵列出 `22.22.2`、`22.x`、`24.15.0`、`24.x`、`26.0.0`、`26.x`。文档任务仅列 `26.x`。
- 每个 Node 选择都启用 `ubuntu-latest` 与 `macos-latest` 的 Bash、`windows-latest` 的 cmd，显式排除 `macos-15-intel` 的 Bash。按平台名合并两个 macOS 运行器会误删有效任务。
- 根任务运行源码入口 `node . test --ignore-scripts`。各工作区使用 `npm test --ignore-scripts --workspace <包名>`。记录运行时要核对实际的命令来源。每个包另有一份 Ubuntu、Node 26.x 的 lint 与 postlint 作业，文档还在拉取请求中比较生成结果。

### 另列的作业

| 工作流 | 作业 | 平台及数量 |
| --- | --- | --- |
| 根 `ci.yml` | `licenses`、`smoke-tests`、`publish-dryrun` | 各 1 项 Ubuntu、26.x |
| 根 `ci.yml` | `windows-shims` | 1 项 Windows、26.x |
| `ci-release.yml` | `lint-all` | 1 项 Ubuntu、26.x |
| `ci-release.yml` | `test-all`，合并根和工作区 | 18 项，另排除 6 项 macOS Intel |
| `ci-release.yml` | `smoke-tests`、`publish-dryrun` | 各 6 项，仅 Ubuntu |

合计 18 份工作流、43 个作业定义，展开后有 344 个启用组合和 103 个排除组合。计数包括 17 份 lint 和 1 份文档比较。各文件的触发条件不同，实际运行还受仓库归属和事件限制。根的打包冒烟与工作区 `@npmcli/smoke-tests` 原测是两个入口，后者在工作区矩阵中包括 Windows。大型安装输入尚缺，见[原测记录](UPSTREAM.md#p1113e-迁移安装回归与第二次冒烟复查)。

### Windows 启动器

根的独立作业使用 cmd，安装 WSL 与 Cygwin，并通过 pwsh 检查 Cygwin 路径。它设置 `WINDOWS_SHIMS_TEST=true` 和 `CYGWIN_ROOT`，单独执行 `test/bin/windows-shims.js`。该作业原有 `--no-coverage` 只用于这次专项，上游普通套件保留原覆盖率约束。

原测包含 `shim contents`、`node-gyp` 和 `run shims`。最后一项列出 cmd、Windows PowerShell、pwsh、Git 的 bin 与 usr/bin 两个 Bash、WSL、Cygwin 共 7 个入口。每个入口声明 8 组参数，覆盖帮助、版本、带空格和逗号的参数、按名和完整路径调用。专项中工具缺失会失败。原有的逐项跳过仍需单列，Cygwin 有 4 项工作目录限制，其余 4 个只按名调用的入口各跳过 2 项完整路径调用。WSL 1 有单独的失败诊断期望。

## 已有证据和移植任务

| 范围 | 已有证据 | 验收还需要什么 |
| --- | --- | --- |
| Linux x64 | 本次 `--local` 在 x86_64、glibc 2.37 上核对两份 [manifest](../scripts/package_release.py) 和 5 个 ELF 文件头。[历史发行检查](UPSTREAM.md#p1113aa-分发复查)在 Linux x64 各构建两次标准包与扩展包，验证安装、迁移、重装、移除和启动器 | 在同一候选版复测，附实际 Node 版本和包摘要。`--local` 只核对 OS、libc、架构声明与构建输入，未验证动态库加载和命令运行 |
| Linux arm64 | 清单映射 `aarch64 → arm64`，脚本识别 ELF64 小端 AArch64 | 在 arm64/glibc 上从构建到迁移独立验收。Linux x64 的结果不能外推 |
| macOS | [启动器](../bin/launcher.cjs)有 POSIX 分支 | 核对工具链、动态库、进程、终端、文件系统大小写与 Unicode 路径、前缀、权限、全局布局和发行包迁移 |
| Windows | [平台模拟](../scripts/js/launcher-platform.cjs)、[路径测试](../scripts/check_config_windows.py)及 [Bash 对照](../scripts/check_launchers.py)覆盖部分行为 | 提供原生程序、路径与句柄接口，核对 cmd、PowerShell、Git Bash、WSL、Cygwin 及原测的输出、退出、权限、升级和移除 |

优先移植以下阻碍构建或安装的接口。每一项都需保留 [原生边界检查](NATIVE.md) 和失败路径回归。

1. **构建与加载。** [Lake 配置](../lakefile.toml)引用 Linux 头文件目录，[打包脚本](../scripts/package_release.py)调用 GNU strip。为目标平台选择工具链和产物格式，核对 [OpenSSL](../native/digest.c)、[zlib](../native/inflate.c)、[libcurl](../native/http-get.c) 的动态库加载与 HTTP 回退。当前通过 Linux 系统目录寻找 `libcrypto.so.3`、`libz.so.1`、`libcurl.so.4`。
2. **进程与终端。** [进程实现](../native/process.c)使用 `pipe2`、`execve`、信号和等待状态，[终端](../native/terminal.c)依赖 termios。保留参数、子进程环境与退出语义，核对取消、信号转发和输入回显恢复。Windows 还需验证 [cmd](../bin/npm.cmd) 与 [PowerShell](../bin/npm.ps1) 两套包装器的参数与标准输入。
3. **文件、锁与通道。** [请求体](../native/payload.c)使用不可改写的 memfd 和 [procfs 路径](../Vnpm/Runtime/Payload.lean)，[解包](../Vnpm/Runtime/Extract.lean)从 `/proc/self/status` 读取 umask，[链接](../Vnpm/Runtime/BinLinks.lean)调用 GNU ln、readlink。[缓存锁](../native/cache-lock.c)依赖文件描述符、设备号、inode 和纳秒时间戳，[工作区通信](../native/api-channel.c)限定专用 Unix 流套接字。移植要保持请求体隔离、占用检测、错误回滚与子进程不继承通道。
4. **测试隔离。** [回环脚本](../scripts/loopback.sh)与[端口限制](../scripts/test_ports.py)依赖 Linux 的网络命名空间和 Landlock。其他系统先建立等强的隔离测试环境，仅用一次性上游副本、本地模拟服务、独立 HOME、前缀和缓存。不能用改写平台变量替代原生验收。

每次实测应留下候选提交、基线、机器与工具链、Node 的请求版本和实际版本、产物摘要、测试入口、原始报告、失败及跳过原因。上游原测、双实现对照与 vnpm 发行检查分别记账。
