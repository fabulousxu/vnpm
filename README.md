# vnpm · Formal Verified NPM

vnpm 用 Lean 4 实现 npm 与 npx，兼容基线为 [npm 12.2.3](docs/UPSTREAM.md)。项目自身版本为 0.1.0。当前可在 Linux 的临时项目中试用，保留系统原有 npm。

- [命令矩阵](docs/COMMANDS.md)列出 68 个顶层命令、11 个子命令、56 个别名和 191 个全局配置键。每个可执行路径都有代表性差分用例。
- [工作区接口](docs/WORKSPACES.md)覆盖 Arborist、配置库和 10 个 libnpm 库。Node 适配器负责 JS 对象、回调、事件和流的衔接，调用随包安装的 Lean 程序。
- [证明清单](docs/PROOFS.md)记录具体命题、前提和实现调用关系。形式化结论只覆盖已证明的性质。跨平台和安装行为的剩余差异见[路线图](ROADMAP.md#当前进度)和[根原测总账](docs/ROOT-LEDGER.md)。
- 使用[单独准备的离线快照](docs/SMOKE-INPUTS.md)，原版、开发版和打包版分别通过全部 7 份冒烟文件。仓库仅包含索引和小型夹具，缺少完整快照时大型安装仍会失败。

安装 [Git 子包](docs/GIT-SOURCES.md#安装-git-子包)时，建议在地址末尾写 `#HEAD::path:sub` 或 `#<完整提交号>::path:sub`。单写 `#path:sub` 沿用 npm 12.2.3 的行为，可能把仓库根包装进子包目录。需要与原版共用时，优先指定完整提交号。

自建 Git 服务可使用 [Git over SSH](docs/GIT-SOURCES.md#通过-ssh-读取自建仓库)。需要预先登记主机密钥，显式允许该 Git 来源，并通过 SSH 代理提供身份。

## 本地验证

使用 [lean-toolchain](lean-toolchain) 固定的 Lean 4.37.1 和配套 Lake。Lean 工程没有第三方 Lake 包依赖。前台进程接口在 Linux 上使用 [POSIX C 代码](native/process.c)，需要 glibc 开发头文件和随 Lean 安装的 Clang。内容摘要需要 OpenSSL 3 开发头文件，运行时使用系统 `libcrypto.so.3` 和 `/usr/bin/openssl`，HTTP 客户端需要 `/usr/bin/curl`。安装 libcurl 7.85 或更新的开发头文件和兼容的系统 `libcurl.so.4` 可启用[直接读取 HTTP 包](docs/NATIVE.md)的优化，完整差分会实际验证该路径。gzip 归档读取需要 zlib 开发头文件和运行时 `libz.so.1`，详细错误诊断使用 `/usr/bin/gzip`。在仓库根执行以下命令。

```sh
lake build
lake test
python3 scripts/check_proofs.py
lake exe vnpm --version
lake exe vnpm install --help
lake exe vnpm prefix
lake exe vnpm root -g
python3 scripts/differential.py
```

- `lake build` 构建库、证明、`vnpm`、`vnpx`、`vnpm-prefix`、`vnpm-arborist` 和 `vnpm-api`。原生程序位于 `.lake/build/bin/`。`lake test` 检查公理依赖并执行 Lean 回归测试。`scripts/check_proofs.py` 另生成可追溯到各入口的声明清单。
- 在项目中用 `vnpm ls --all` 或 `vnpm ll --json` 检查安装树，`vnpm explain <包名>` 追溯依赖，`vnpm query ':root > *'` 查看直接依赖，`vnpm fund` 列出本地资助信息。`vnpm sbom --sbom-format=spdx` 或 `--sbom-format=cyclonedx` 生成软件物料清单。查询和清单支持 `--package-lock-only`。
- `vnpm init -y` 创建或更新当前目录的清单。去掉 `-y` 逐项确认。用 `vnpm init -y -w packages/example --no-workspaces-update` 创建工作区，必要时可加 `--include-workspace-root`。默认工作区初始化会同步依赖。`--init-module`、项目配置或 `~/.npm-init.js` 可指定 JavaScript 模板。模板以当前用户权限运行，可读写标准流，`--ignore-scripts` 不会阻止它执行。仅在信任项目配置、模板和外部初始化器时使用。
- `vnpm --version` 和 `vnpm -v` 输出兼容基线 `12.2.3`。项目自身版本见 [lakefile.toml](lakefile.toml)。`--versions` 和无参数的 `version` 列出所选工作区、根包、npm 与本机 Node 组件版本。支持写入版本、读取本地 Git 标签与提交。默认执行项目的版本钩子，请仅在可信项目中使用，可传 `--ignore-scripts` 禁用。在 Git 仓库中默认可能提交并打标签，可传 `--no-git-tag-version` 禁用。工作区写入后默认会同步依赖，可传 `--no-workspaces-update` 关闭。
- `vnpm install --ignore-scripts --no-audit` 在项目中安装依赖，`vnpm ci --ignore-scripts --no-audit` 会清理现有安装目录。仅在隔离的测试项目中使用原型。
- `vnpm run` 列出脚本。用 `vnpm run <名称> -- <参数>` 或 `vnpm test` 运行可信项目脚本。显式运行时 `--ignore-scripts` 仅关闭附加的 pre、post 钩子，主脚本仍会执行。
- [差分脚本](scripts/differential.py) 需要 Git、Bash、支持 tarfile 数据过滤的 Python 3 以及符合上游要求的 Node。SSH 回环测试还需要 C 编译器、libssh 开发文件、OpenSSH 的客户端、密钥工具和代理。固定 HTTPS 域名的本地测试使用 Linux Landlock ABI 4 或以上限制子进程连接端口，当前支持 x86_64、aarch64。已在 Linux、Python 3.11.8、Node 24.21.0 验证。默认只读 `~/projects/npm-src` 中的固定提交，可设置 `NPM_SRC` 指向其他本地克隆。脚本从该提交导出临时目录，重建本地工作区链接，使用隔离环境、模拟注册表与受控项目比较命令、依赖树、锁文件、脚本事件、请求和实际文件。完整差分包含分发检查，需要预先准备好的上游开发依赖。生成的原始结果保存在 `.lake/build/`，请预留足够空间。

- [Shell 补全对照](scripts/check_shell_completion.py)运行 `python3 scripts/check_shell_completion.py`。需要 Bash、带有 zpty 与 compinit 的 Zsh 及支持 `-N` 的 Fish。默认差分包含 Bash 两种回调。本专项还启动私有 Zsh 终端并在 Fish 内通过 `complete -C` 核对候选。所有 Shell 都使用临时 HOME 和固定的 npm 导出。

## 本地分发

在已准备好上游开发依赖的 Linux/glibc 主机上运行以下命令。需要 Node 和 GNU binutils，以及支持创建用户与网络命名空间的环境。命令仅生成私有归档，在 `.lake/dist/<摘要>/` 输出文件。

```sh
python3 scripts/package_release.py
python3 scripts/package_release.py --with-workspaces
```

标准包提供 `vnpm` 和 `vnpx`。文件名以 `-workspaces.tgz` 结尾的扩展包还包含 `vnpm-arborist` 和工作区库。在空的临时项目中使用 `vnpm install --offline --ignore-scripts --no-audit --no-fund /绝对路径/扩展包.tgz`，随后可通过子路径访问工作区。根入口 `require('vnpm')` 保留 npm 已移除 JS API 的报错。

```js
const Arborist = require('vnpm/workspaces/arborist')
const { normalizeFunding } = require('vnpm/workspaces/libnpmfund')

console.log(normalizeFunding('https://example.invalid/sponsor'))
new Arborist({ path: process.cwd(), offline: true }).loadActual()
  .then(tree => console.log(tree.inventory.size))
```

运行 `python3 scripts/check_release.py` 和 `python3 scripts/check_release.py --with-workspaces` 分别检查两种归档的可复现性、本地与全局安装、换目录、重装、`ci` 和卸载。扩展包测试另在相同版本间切换两种归档，检查旧文件清理和缺失启动器的恢复。所有安装操作使用临时目录。

## 帮助文档与原版测试

运行 `python3 scripts/upstream.py stage-docs` 将固定版本生成的帮助资源放到 `.lake/build`，随后可用 `lake exe vnpm help-search ERESOLVE`。无文档时搜索结果为空。普通快速帮助不需要生成资源。

`python3 scripts/upstream.py check-docs` 在临时副本生成文档并进行完整语料的搜索和手册查看差分。`python3 scripts/upstream.py test` 在独立副本运行 npm 的根 TAP 套件。`python3 scripts/upstream.py workspace config libnpmversion libnpmfund arborist` 运行指定工作区 TAP，Arborist 需要系统能加载 `LC_ALL=sk`。这些命令还需要参考仓库已有配套根目录和文档开发依赖，详见 [上游地图](docs/UPSTREAM.md)。

## 项目导航

| 入口 | 内容 |
| --- | --- |
| [ROADMAP.md](ROADMAP.md) | 分阶段目标、全部命令归属、验证边界与当前进度 |
| [AGENTS.md](AGENTS.md) | 只读上游、测试保真和 Lean 证明约定 |
| [docs/UPSTREAM.md](docs/UPSTREAM.md) | npm 仓库结构、调用链、测试入口与隔离要求 |
| [docs/PERFORMANCE.md](docs/PERFORMANCE.md) | 本地与模拟注册表安装测量、资源用量和适用范围 |
| [docs/NATIVE.md](docs/NATIVE.md) | 进程、终端、归档及系统库的原生边界 |
| [Main.lean](Main.lean) / [Vnpm/CLI](Vnpm/CLI) | 可执行入口、命令目录与解析 |
| [Vnpm/Graph](Vnpm/Graph) / [Vnpm/Lockfile](Vnpm/Lockfile) | 实际树、虚拟树、锁格式与依赖查询 |
| [Vnpm/Proofs](Vnpm/Proofs) / [Tests](Tests) | 解析定理、测试和差分探针 |
