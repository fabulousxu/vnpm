# 大型安装冒烟测试的离线输入

[预检脚本](../scripts/check_smoke_inputs.py)只读 npm 固定提交 `7acc37758c66bd6c7fb04d80e21b61c2e886a71a` 的 Git 对象。它核对文件、版本和摘要，在进程内调用[冒烟服务的分发函数](../scripts/smoke_registry.py)。无需外网、个人缓存或开发依赖，不会解包或执行第三方脚本。

在 vnpm 根目录运行以下命令。默认读取 `~/projects/npm-src`，也可通过 `NPM_SRC` 指定含相同提交的本地仓库。

```sh
python3 scripts/check_smoke_inputs.py
python3 scripts/check_smoke_inputs.py --json
python3 scripts/test_smoke_inputs.py
```

| 预检退出码 | 含义 |
| --- | --- |
| 0 | 本次清点的有锁归档及无锁直接请求具备匹配字节，分发函数也能返回这些数据。无锁传递依赖、TLS 和实际安装仍须单独验证 |
| 1 | 清点成功，但缺少输入或服务无法返回匹配内容。当前固定提交为此状态，`--json` 仍会输出完整报告 |
| 2 | 无法完成清点，例如缺少基线、锁位置异常、重复键、同一 URL 的摘要冲突 |

[独立回归](../scripts/test_smoke_inputs.py)验证清点程序，包括小样本的完整和缺失状态、真实报告的非零退出以及与固定提交逐项对照。回归通过只说明报告准确，不能记作冒烟通过。

## 固定输入与缺口

上游 `smoke-tests/test/large-install.js` 中的 `large install` 使用锁文件，`large install, no lock and low memory` 省略锁文件且限制 Node 老生代堆大小。两者都执行 `install --no-audit --no-fund` 并检查新增包数量。下表取自 `smoke-tests/test/fixtures/large-install/` 的清单与锁文件。

| 项目 | 预检结果 |
| --- | --- |
| 归档来源 | 固定树各 `test/fixtures/` 下 773 个常规归档文件，其中 760 个位于 Arborist 的 `registry-mocks/content/` |
| 有锁归档 | 1,178 个不同的 URL，109 个有 SHA-512 匹配的字节，缺 1,069 个 |
| 有锁位置 | 1,306 个安装位置，182 个有匹配字节，缺 1,124 个。包括别名、嵌套和可选包，实际平台可能不安装全部位置 |
| 无锁直接请求 | 44 个普通依赖和 82 个开发依赖。100 个缺元数据，24 个有元数据但未列出对应版本或标签，2 个列出版本但缺归档 |
| 分发函数 | 1,178 个归档路径和 126 个根元数据路径全部返回 404。当前只向代理原测提供 `abbrev` 元数据和 `abbrev@1.0.4` 的归档 |

无锁请求中，`argparse@2.0.1` 和 `eslint-plugin-node@11.1.0` 可从已有元数据找到目标版本。另一个容易混淆的请求为 `@emotion/react` 的标签 `11.10.`。清点时必须查标签指向的版本，不能直接用锁中的 `11.11.1` 替代。

## 读取 JSON 报告

- `revision`、`project` 定位基线和原始输入。归档按原始字节计算 SHA-512，接受的文件后缀为 `.tgz`、`.tar`、`.tar.gz`。同名文件不足以确认匹配，多个路径下的相同字节只为一个 URL 记一次匹配。
- `locked` 按 URL 分组。每项带有包名、版本、URL、锁摘要、匹配文件路径 `archives` 和所有 `locations`，保留开发、可选、系统、架构和脚本标记。`endpoint` 单列分发状态及响应摘要。
- `unlockedRoots` 逐项保留清单分组、请求和规格类型。分别核对 Arborist 的精简、完整元数据，记录各自的源文件、版本和归档。用原始版本或标签判断 `absent`、`unlisted`、`advertised`，有锁数据仅作对照。此处只处理固定清单的精确版本及标签。
- `summary` 分开汇总文件匹配、安装位置和分发情况。分发检查使用 GET 及安装用精简元数据请求头，元数据和所选归档都能取得且归档摘要匹配才计入 `servedRoots`。

## P11 B8 的独立快照与验收

固定上游树自身的缺口仍可由预检复现。`2bc9046` 增加显式的 `--large-snapshot` 参数。未提供这个参数时，原有的离线服务、预检退出码和代理测试断言全部保留。三个模式都在 Linux x86_64、Node 24.21.0 上以独立网络命名空间运行，输入只含固定提交导出的项目、私有测试 CA 及本地只读数据。

| 冻结的 `2bc9046` | TAP 文件 | 退出码 | 本地 GET | 不同请求路径 | 未提供路径 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 原版 npm | 7/7 | 0 | 3,737 | 2,711 | 0 |
| vnpm 开发版 | 7/7 | 0 | 3,410 | 2,711 | 0 |
| vnpm 打包后全局安装 | 7/7 | 0 | 3,410 | 2,711 | 0 |

三次均执行有锁和无锁两种大型安装。原始 TAP 的断言匹配 `added … packages`，没有核对整个安装树。原测的 `--max-old-space-size=500` 仅限制 Node 的老生代堆，不能用它证明原生 Lean 进程的内存上限。每次都要求 `abbrev` 代理元数据和归档各请求一次，运行后复查所有原始输入的 SHA-256。完整 TAP 保留在调用方的标准输出，服务记录位于 `.lake/build/smoke-registry/`。原版并发调度会影响重复请求数量，表中列实际观测值。

### 数据范围

[固定索引](../Tests/Fixtures/Smoke/index.json)的 SHA-256 为 `d54e9475ec20513fb76bbaa36bc79b451f644d3340c040a3ad2d0aa408592712`。仅在数据准备阶段匿名读取公开注册表的 HTTPS 静态响应，未向 npm 提交请求体、账户或凭据。Git 只保存索引，安装与差分过程不联网。

- 1,118 份完整元数据共 430,934,088 字节，逐份登记 SHA-256。注册表随时间变化，后续下载的同名文件可能与本次快照不同。
- 1,178 份有锁归档共 208,999,473 字节，由固定锁的 SHA-512 约束。无锁解析得到 1,339 个安装位置和 1,216 个不同归档，新增 475 份、18,474,203 字节。额外归档同时对照元数据中的包名、版本、URL 和完整性。合并后的 1,653 份归档逐一核对清单、文件类型、相对路径与重复成员。服务每次读取时再次验证字节。
- 单独查询 `@emotion/react` 时没有 `11.10.` 标签。原版对完整依赖图的独立解析选出 `11.14.0`，有锁输入仍为 `11.11.1`。没有增设标签或改写根清单。准备阶段生成的锁只用作归档清单，绝不复制到无锁测试目录。
- 根清单只有名称、版本和两组依赖，无工作区及脚本授权。归档审查发现 `esbuild@0.14.54` 和 `esbuild@0.19.2` 的 `postinstall`。`fsevents` 的锁标记与其归档清单分别核对。没有批准执行第三方依赖脚本。服务启动前核对已审阅的钩子集合，变化即停止。原版执行条件见 `workspaces/arborist/lib/arborist/rebuild.js`。Lean 路径见 [ungranted_stages](../Vnpm/Proofs/Build.lean)，该定理只覆盖声明的前提和实际两次阶段调用。

### 离线使用

[导入清单](../scripts/smoke_snapshot.py)按固定锁和索引计算每个文件的相对路径、原始 URL 和摘要。`--plan` 只打印 JSON。准备独立本地目录，将已有的已核验归档和元数据按清单放置，并将固定索引复制为该目录的 `index.json`。目录不得包含指回源仓库的链接。测试进程的 `TMPDIR` 要在两个源码树以外。

```sh
python3 scripts/smoke_snapshot.py --plan
python3 scripts/test_smoke_snapshot.py
python3 scripts/smoke_snapshot.py "$SNAPSHOT"
python3 scripts/smoke.py --fixture-registry --large-snapshot "$SNAPSHOT" original
python3 scripts/smoke.py --fixture-registry --large-snapshot "$SNAPSHOT" development
python3 scripts/smoke.py --fixture-registry --large-snapshot "$SNAPSHOT" packed
```

若使用不同时间的完整离线元数据，另建快照目录和全新的报告目录。元数据放在 `full/` 下，文件名为小写十六进制的 `SHA-256(请求路径)`，作用域分隔符采用 `%2f`。归档直接放在快照根目录，按原始请求路径的 SHA-256 命名。用[独立解析](../scripts/resolve_smoke_snapshot.py)查看缺少的路径及生成的锁，补齐已核验的本地输入后再创建新索引。解析仅执行固定原版的 `--package-lock-only --ignore-scripts`，禁止真实安装，`--index` 拒绝覆盖已有索引。

```sh
bash scripts/loopback.sh python3 scripts/resolve_smoke_snapshot.py "$NEW_SNAPSHOT" "$NEW_REPORT"
python3 scripts/smoke_snapshot.py "$NEW_SNAPSHOT" --index --supplement "$NEW_REPORT/package-lock.json"
```

每个新快照须以实际索引摘要和实测结果单独记录。早期未提供完整数据时的 6/7 失败见[原测记录](UPSTREAM.md#p1113e-迁移安装回归与第二次冒烟复查)。

### 大型安装逐项对照

[独立对照](../scripts/compare_smoke_tree.py)只读取本地快照。使用原始项目清单，分别提供和省略固定的项目锁。关闭脚本、审计和资助提示，输出 JSON。每次从独立的空缓存开始，复用同一回环地址和项目位置。此检查补充上游冒烟，需另行指定一个不存在的报告目录。

```sh
python3 scripts/test_compare_smoke_tree.py
bash scripts/loopback.sh python3 scripts/compare_smoke_tree.py "$SNAPSHOT" "$NEW_REPORT"
```

每次安装保存退出结果、标准输出、标准错误、HTTP 序列、逐路径次数、项目和缓存清单、项目锁与隐藏锁。清单按相对路径记录类型、模式、普通文件的 SHA-256 或符号链接内容。索引行先用原始校验和及进程起止范围核对，再另存消去对应时间字段的比较结果。原始缓存仍参加严格比较。任一差异、失败、锁缺失或缺少响应都会导致非零退出。`summary.json` 和两份 `*-diff.json` 区分每种观察，不能仅按安装子进程返回值判定相等。

在 Linux x86_64 和 Node 24.21.0 上，`975735d` 的可执行文件 SHA-256 为 `33f337b259519b644c6af3ce63fd68afe5194fe8704313f45a64175ed903163c`。使用上述固定索引和原始归档。两轮所有子进程均退出 0，均无缺少的响应。有锁项目清单 87,340 项，无锁 90,861 项，两份锁和项目清单都逐字一致。下表的路径差异按请求次数不同的路径计，校验后索引差异按文件计。

| 可用逻辑处理器 | 安装方式 | 两侧各自 GET 次数 | 路径差异 | 校验后索引差异 |
| ---: | --- | ---: | ---: | ---: |
| 24 | 有锁 | 1,264 | 0 | 0 |
| 24 | 无锁 | 2,469 | 11 | 8 |
| 1 | 有锁 | 1,264 | 0 | 0 |
| 1 | 无锁 | 2,395 | 0 | 0 |

两轮严格对照均退出 1。原始缓存和请求序列四组都不同，无锁安装的标准错误次序也不同。原始缓存含每次运行生成的时间字段。单核也未保证整体顺序一致。9 项[比较器单测](../scripts/test_compare_smoke_tree.py)另行核对检测能力。
