# 手册生成与原测对照

本批覆盖固定 npm 12.2.3 的 Markdown 生成和 `test/lib/docs.js`。命令目录沿用 [CLI 入口](../Vnpm/CLI/Command.lean)和[用法数据](../Vnpm/CLI/Usage.lean)，参数描述共用 [ConfigHelp](../Vnpm/Api/ConfigHelp.lean) 的换行逻辑。生成过程不从待对照的 TAP 快照取值。

## 从输入到发行包

1. [字段提取](../scripts/manual_data.py)在独立导出中读取 191 条全局定义和 18 条命令局部定义。上游提供描述文字、默认值和类型的说明文本等元数据。差分从固定提交重新提取并逐字节核对[输入表](../Vnpm/Documentation/Data.lean)。表内没有完整 Markdown 页面。
2. [构建脚本](../scripts/build_manual.py)从 Git 对象读取 `docs/lib/content` 下的 87 个模板。每个路径必须位于规定的栏目内，每页必须是普通文件，路径不能重复。脚本把路径与正文交给[构建入口](../Manual.lean)，程序只读标准输入并将生成结果写到标准输出。
3. [Lean 渲染器](../Vnpm/Documentation/Manual.lean)保留模板头，替换正文版本、命令概要、参数、子命令表、配置和短写。局部定义优先于同名全局定义。必需标记缺失或重复、命令或配置定义未知、页值类型错误时整批失败。重复标记拒绝是 vnpm 的额外构建约束。模板头仅覆盖固定版本使用的 LF 分隔格式。
4. [开发版暂存](../scripts/upstream.py)与[发行打包](../scripts/package_release.py)都先与独立运行的上游文档生成器核对路径集合和每一页字节，再写入 Lean 生成的 Markdown。发行包不需要调用构建入口。89 份 HTML 与 89 份 man 页面仍由独立导出的上游构建脚本生成，尚未迁移这两种转换器。

## 验收范围

在 vnpm 根目录使用与默认差分相同的隔离环境。`check-docs` 需要上游地图中列出的文档构建依赖。

```sh
lake build vnpm vnpm-api vnpm-manual resolveProbe dataProbe
lake test
python3 scripts/check_manual.py
python3 scripts/check_flat_doc.py
python3 scripts/upstream.py check-docs
```

- [快照读取器](../scripts/check_manual.py)直接读取固定 Git 对象内的 80 个快照项，保留反引号、反斜杠和空白。70 个用法快照包含 68 个顶层命令以及 `npm` 和 `npx`。另核对 9 个目录、别名、接口、基本用法、配置与短写快照。其中 `deref` 的 JavaScript 函数签名只检查上游接口，实际 Lean 名称解析由单独的差分验证。
- [完整配置快照](../scripts/check_flat_doc.py)使用 vnpm 的 `Config.load` 和 `Config.flat`，保留 `undefined`、键顺序与空原型对象。测试适配器依上游宿主约定追加 Node 版本、来自安装清单的 npm 版本和实际命令名。只在规定字段中替换临时根、node-gyp 所在的受控运行时路径及 Node 位置。宿主的这三项赋值仍属于适配器。
- 2026-12-26 在 Linux x86-64 生成 265 份文档，87 页 Markdown 逐字节一致。9 组实际帮助搜索和 20 组查看器对照均比较退出、标准输出、标准错误和文件副作用。完整配置快照另行逐字节核对。
- [渲染证明](../Vnpm/Proofs/Manual.lean)给出参数集合与互斥展开的充要条件、唯一性、两种排序的置换性质、标记替换的成功条件，以及批处理成功时的路径、下标和内容对应关系。[描述证明](../Vnpm/Proofs/DefinitionDoc.lean)覆盖 UTF-16 宽度、列宽边界、共享格式化器与代码块。排序器的实际区域设置、模板来源、外部构建器和文件写入仍需运行验证。

参见[上游地图](UPSTREAM.md)和[证明清点方法](PROOFS.md)。
