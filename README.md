# vnpm · Formal Verified NPM

用 Lean 4 重写 npm 与 npx。当前是早期原型，兼容目标为 npm 12.2.3。已实现顶层名称和参数扫描、版本开关、快速帮助、配置优先级，以及 POSIX 下常见的 `prefix`、`root` 路径查询。**尚不能安装、运行或发布包。** 兼容性范围见路线图。

## 本地验证

使用 [lean-toolchain](lean-toolchain) 固定的 Lean 4.37.1 和配套 Lake。Lean 工程没有第三方包依赖。在仓库根执行以下命令。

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
- `vnpm --version` 和 `vnpm -v` 输出兼容基线 `12.2.3`。项目自身版本见 [lakefile.toml](lakefile.toml)。完整的配置加载、`--versions` 和 `version` 子命令尚待实现。
- [差分脚本](scripts/differential.py) 需要 Git、支持 tarfile 数据过滤的 Python 3 以及符合上游要求的 Node。已在 Linux、Python 3.11.8、Node 24.21.0 验证。默认只读 `~/projects/npm-src` 中的固定提交，可设置 `NPM_SRC` 指向其他本地克隆。脚本将归档解到临时目录，重建本地 workspace 链接，离线比较命令名、参数扫描、版本开关、快速帮助、配置和路径命令。无需在参考仓库安装依赖。

## 项目导航

| 入口 | 内容 |
| --- | --- |
| [ROADMAP.md](ROADMAP.md) | 分阶段目标、全部命令归属、验证边界与当前进度 |
| [AGENTS.md](AGENTS.md) | 只读上游、测试保真和 Lean 证明约定 |
| [docs/UPSTREAM.md](docs/UPSTREAM.md) | npm 仓库结构、调用链、测试入口与隔离要求 |
| [Main.lean](Main.lean) / [Vnpm/CLI](Vnpm/CLI) | 可执行入口、命令目录与解析 |
| [Vnpm/Proofs](Vnpm/Proofs) / [Tests](Tests) | 解析定理、测试和差分探针 |
