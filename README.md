# vnpm · Formal Verified NPM

用 Lean 4 重写 npm 与 npx。当前是早期原型，兼容目标为 npm 12.2.3。已实现顶层名称和参数扫描、版本开关、快速帮助、文档搜索、Shell 补全、配置优先级、工作区根探测、配置读写与列表、包规格解析、语义版本范围与选择、清单初始化 `init`、清单查询及修改 `pkg get/set/delete/fix`，版本管理、已安装依赖图、归档读取、缓存维护、包内容比较 `diff` 和环境检查 `doctor`、注册表只读查询（`ping`、`view`、`search`、`outdated`）和 POSIX 下常见的 `prefix`、`root` 路径查询。已支持部分依赖解析、安装、更新、卸载和脚本运行场景。尚未完成安装钩子授权和发布流程。兼容性范围见路线图。

## 本地验证

使用 [lean-toolchain](lean-toolchain) 固定的 Lean 4.37.1 和配套 Lake。Lean 工程没有第三方 Lake 包依赖。前台进程接口在 Linux 上使用 [POSIX C 代码](native/process.c)，需要 glibc 开发头文件和随 Lean 安装的 Clang。内容摘要需要 OpenSSL 3 开发头文件，运行时使用系统 `libcrypto.so.3` 和 `/usr/bin/openssl`，HTTP 客户端需要 `/usr/bin/curl`。安装 libcurl 7.85 或更新的开发头文件和兼容的系统 `libcurl.so.4` 可启用[直接读取 HTTP 包](docs/NATIVE.md)的优化，完整差分会实际验证该路径。gzip 归档读取需要 zlib 开发头文件和运行时 `libz.so.1`，详细错误诊断使用 `/usr/bin/gzip`。在仓库根执行以下命令。

```sh
lake build
lake test
lake exe vnpm --version
lake exe vnpm install --help
lake exe vnpm prefix
lake exe vnpm root -g
python3 scripts/differential.py
```

- `lake build` 构建库、证明和 `.lake/build/bin/vnpm`。`lake test` 检查定理的公理依赖并运行命令名及参数回归。
- 在项目中用 `vnpm ls --all` 或 `vnpm ll --json` 检查安装树，`vnpm explain <包名>` 追溯依赖，`vnpm query ':root > *'` 查看直接依赖，`vnpm fund` 列出本地资助信息。`vnpm sbom --sbom-format=spdx` 或 `--sbom-format=cyclonedx` 生成软件物料清单。查询和清单支持 `--package-lock-only`。
- `vnpm init -y` 创建或更新当前目录的清单。去掉 `-y` 逐项确认。用 `vnpm init -y -w packages/example --no-workspaces-update` 创建工作区，必要时可加 `--include-workspace-root`。默认工作区初始化会同步依赖，外部初始化器尚未接入。
- `vnpm --version` 和 `vnpm -v` 输出兼容基线 `12.2.3`。项目自身版本见 [lakefile.toml](lakefile.toml)。`--versions` 和无参数的 `version` 列出所选工作区、根包、npm 与本机 Node 组件版本。支持写入版本、读取本地 Git 标签与提交。默认执行项目的版本钩子，请仅在可信项目中使用，可传 `--ignore-scripts` 禁用。在 Git 仓库中默认可能提交并打标签，可传 `--no-git-tag-version` 禁用。工作区写入后默认会同步依赖，可传 `--no-workspaces-update` 关闭。
- `vnpm install --ignore-scripts --no-audit` 在项目中安装依赖，`vnpm ci --ignore-scripts --no-audit` 会清理现有安装目录。仅在隔离的测试项目中使用原型。
- `vnpm run` 列出脚本。用 `vnpm run <名称> -- <参数>` 或 `vnpm test` 运行可信项目脚本。显式运行时 `--ignore-scripts` 仅关闭附加的 pre、post 钩子，主脚本仍会执行。
- [差分脚本](scripts/differential.py) 需要 Git、Bash、支持 tarfile 数据过滤的 Python 3 以及符合上游要求的 Node。固定 HTTPS 域名的本地测试使用 Linux Landlock ABI 4 或以上限制子进程连接端口，当前支持 x86_64、aarch64。已在 Linux、Python 3.11.8、Node 24.21.0 验证。默认只读 `~/projects/npm-src` 中的固定提交，可设置 `NPM_SRC` 指向其他本地克隆。脚本将归档解到临时目录，重建本地 workspace 链接，离线比较命令名、参数扫描、版本开关、快速帮助、文档搜索、配置和路径命令。无需在参考仓库安装依赖。

## 帮助文档与原版测试

运行 `python3 scripts/upstream.py stage-docs` 将固定版本生成的帮助资源放到 `.lake/build`，随后可用 `lake exe vnpm help-search ERESOLVE`。无文档时搜索结果为空。普通快速帮助不需要生成资源。

`python3 scripts/upstream.py check-docs` 在临时副本生成文档并进行完整语料的搜索和手册查看差分。`python3 scripts/upstream.py test` 在独立副本运行 npm 的根 TAP 套件。`python3 scripts/upstream.py workspace config libnpmversion libnpmfund arborist` 运行指定工作区 TAP，Arborist 需要系统能加载 `LC_ALL=sk`。这些命令还需要参考仓库已有配套根目录和文档开发依赖，详见 [上游地图](docs/UPSTREAM.md)。

## 项目导航

| 入口 | 内容 |
| --- | --- |
| [ROADMAP.md](ROADMAP.md) | 分阶段目标、全部命令归属、验证边界与当前进度 |
| [AGENTS.md](AGENTS.md) | 只读上游、测试保真和 Lean 证明约定 |
| [docs/UPSTREAM.md](docs/UPSTREAM.md) | npm 仓库结构、调用链、测试入口与隔离要求 |
| [Main.lean](Main.lean) / [Vnpm/CLI](Vnpm/CLI) | 可执行入口、命令目录与解析 |
| [Vnpm/Graph](Vnpm/Graph) / [Vnpm/Lockfile](Vnpm/Lockfile) | 实际树、虚拟树、锁格式与依赖查询 |
| [Vnpm/Proofs](Vnpm/Proofs) / [Tests](Tests) | 解析定理、测试和差分探针 |
