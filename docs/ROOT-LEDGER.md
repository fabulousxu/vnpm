# 根 CLI 原测总账

[原测索引器](../scripts/root_ledger.py)把固定的 npm 12.2.3 根 TAP 报告与 [vnpm 证据分片](../scripts/root_evidence/)逐项连接。它能核对原测输入、编号、分组及证据位置。报告里 `vnpm_results` 固定为空，差分和 Lean 测试的运行结果须在同一候选提交上另行取得。[工作区适配原测](WORKSPACES.md)和冒烟测试单独验收。

## 基线和编号

2026-12-26 在 Linux 上用 [隔离驱动](../scripts/upstream.py)运行 npm `7acc37758c66bd6c7fb04d80e21b61c2e886a71a` 的原始根套件，退出 0，文件计划为 129，原版报告的语句、分支、函数和行覆盖率均为 100%。保留原测按平台跳过的 8 项。下表只描述这份原版报告。

**覆盖率分母。** 原版覆盖表逐项列出 139 个 JS 文件。固定提交中 `index.js`、`bin/`、`lib/` 和 `scripts/disable-agent-for-tests.js` 这组路径下共有 142 个 JS 文件。其中 `lib/commands/config.js`、`lib/commands/install-ci-test.js` 与 `lib/commands/install-test.js` 都有对应原测，覆盖表未单列这三个实现文件。不能由此推断其覆盖程度。报告的 `coverage` 字段同时保存实列路径和上述范围中未列出的路径。

| 原测区域 | 文件 | 具名节点 | 归在具名节点下的直接结果 | 文件根直接结果 |
| --- | ---: | ---: | ---: | ---: |
| `test/lib/commands/` | 77 | 1,790 | 2,911 | 0 |
| `test/lib/utils/` | 33 | 484 | 1,302 | 0 |
| 其余入口与公共行为 | 19 | 412 | 2,103 | 3 |
| **合计** | **129** | **2,686** | **6,316** | **3** |

合计有 6,319 个直接结果，含上述 8 项平台跳过。具名节点、匿名子测试、直接结果和覆盖表中的源码文件分别计数，不能相加作为用例数。

- `ids` 按文件内具名 `# Subtest:` 的先序从 1 编号，含嵌套节点。标题保留原文、大小写、转义和尾部空格。报告还列出完整标题路径、该路径的出现序号、TAP 行号、计划数和该节点直接观察的断言文本。文件之间允许并发调度。
- 标题路径不能单独作键。`test/lib/arborist-cmd.js` 的 7、8，`test/lib/commands/diff.js` 的 13、20 和 `test/lib/commands/fund.js` 的 6、7 各自成对重名。每次出现均须单独占有相应编号。
- 160 个具名节点只容纳子测试，另有 58 个节点自报 `1..0`。这两类的直接断言均为空，保留计划和来源供复核。`test/lib/utils/reify-output.js` 中 164 个匿名子测试的计划与断言归入 `packages changed message`，即该文件的第 16 个具名节点。
- 文件根直接结果使用 `direct` 和文件内原始 TAP 序号，独立于 `ids`。`test/index.js` 的第 1、2 项检查模块入口与抛错。`test/lib/cli/global-prefix.js` 的第 5 项在本机跳过，另 7 个跳过结果属于 `test/bin/windows-shims.js`。须另在适用平台执行。

[P11 抽样](P11-PLAN.md)中，`ls.js`、`install.js` 和 `config.js` 共 267 个具名节点，`display.js`、`validate-lockfile.js` 和 `get-workspaces.js` 共 49 个，`npm.js`、`entry.js` 和 `npx-cli.js` 共 82 个。九份合计 398 个具名节点、1,025 个直接结果，含 31 个纯容器和 2 个零计划节点。文件规模差异较大，应按各组实际断言和缺口评估工作量。

## 分片复核记录

2026-12-26 的六份映射覆盖全部编号，索引和分组连接检查通过。下表统计具名节点。前六行按分片划分，A4 和 B1 两行按抽样范围重新划分同一总体。分组数是分片中的记录数，单个分组可指向多个参数化节点。两个文件根断言另有差分证据，一个文件根断言受平台限制。

| 范围 | 文件 | 具名 | 分组 | 差分 | 模型 | 缺口 | 差异 | 平台 | 参考 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `cli` | 14 | 226 | 112 | 203 | 2 | 0 | 0 | 0 | 21 |
| `tree` | 16 | 495 | 234 | 427 | 21 | 0 | 1 | 0 | 46 |
| `exec` | 20 | 455 | 230 | 399 | 20 | 0 | 2 | 0 | 34 |
| `release` | 27 | 614 | 282 | 538 | 23 | 0 | 4 | 0 | 49 |
| `utils` | 33 | 484 | 255 | 381 | 70 | 0 | 1 | 0 | 32 |
| `launch` | 19 | 412 | 146 | 318 | 30 | 0 | 9 | 8 | 47 |
| **合计** | **129** | **2,686** | **1,259** | **2,266** | **166** | **0** | **17** | **8** | **229** |
| A4 抽样 | 9 | 398 | 182 | 329 | 21 | 0 | 5 | 1 | 42 |
| B1 其余 | 120 | 2,288 | 1,077 | 1,937 | 145 | 0 | 12 | 7 | 187 |

**未证等价的范围。** 160 个纯容器均列作参考，其余参考项还包括 JS 返回值、对象身份、事件或异常注入。零计划节点可以有命令执行、模拟调用等观察，直接断言计数仍为零。对照、模型和平台分支分别验收，分片覆盖所有编号不能证明全部行为等价。以下已知差异保留原版断言，按总账中的证据复核。

- `npm-shim.js` 的全局入口选择受 vnpm 发行约束。诊断差异还涉及 `npm-prefix.js` 和 `npm-shim.js` 的配置加载失败，以及 `doctor.js` 缺少 Git 时原版附加的 JS 调用栈。
- `entry.js`、`npm.js` 和 `token.js` 中，vnpm 在日志中对敏感 URL 和命令参数采用更大范围的遮盖，并且不回显测试服务返回的密码。进程标题单独观察。在 Linux 上以 Node 入口执行 `ls` 时，原版将 `process.title` 改为 `npm ls`，vnpm 的 Node 父进程保留初始值。这里没有验证操作系统如何显示真实用户参数。
- `publish.js` 的模拟身份交换受独立配置的注册表范围和试运行条件限制。`oidc.js` 的旧配置引用被原位更新，Lean 中已取出的值保留旧快照。两边在下一次请求前都清除旧覆盖。
- `ci.js` 第 18 项中，根清单没有脚本，解包后才发现未获准的构建。两侧都拒绝安装并撤销新包，vnpm 还恢复了原版已清理的旧文件。带根脚本的观察独立记录。
- `cache.js` 第 6 项同时添加两个包。两端均先查询两份元数据。原版后续请求会随缓存写入时间交错，vnpm 依次处理各批请求。[多包缓存测试](../scripts/check_tarball.py)保存原序列，比较首轮顺序、逐包请求链和全部缓存内容。独立调用仍须按包依次完成。另测一包成功而另一包失败时，npm 可能在前者写完前退出，vnpm 会保留已完成的写入。这类竞争仍未对齐。

**审批写入的比较层次。** `allow-scripts-writer.js` 第 45 项经[同层对照](UTILS-TAP.md#安装脚本策略写入)从差异转为差分。两端直接调用写入器都给出版本拒绝警告，先分组时都给出缺少可信名称的提示并排除该节点。原先跨层比较的 89/90 记录和精确差异断言保留。未把该结果推广到完整交互流程。

**来源证明。** [三组命令对照](../scripts/check_attestation_services.py)使用上游模拟服务的本地响应，核对自动启用及显式启用时的请求顺序、双流、文件和附件。保存每份原始请求，按本次临时公钥核验签名，并对两个长度字段分开计数，再比较其余字节。这里没有外部证书或透明日志的背书。工作区两种顺序和可见性异常另核对[配置与诊断](../scripts/check_attestation_options.py)。[原有验证器测试](../scripts/check_sigstore.py)对两份归档证明仍要求 `TIMESTAMP_ERROR`。

`publish.js` 第 83、84 项由[文件来源对照](../scripts/check_attestation_files.py)覆盖。原测模拟打包和验证成功，断言成功行、附件存在和该附件等于传入的证明。这里使用[固定归档](../Tests/Fixtures/Provenance/README.md)和上游 `valid-tuf-js-attestations.json`，两个实现均运行真实验证器。两边在独立 HOME 中预置同一个本地 TUF 测试根，信任材料目标逐字节取自上游 Sigstore 的种子文件。验证范围限于该离线测试根与这些材料。三组成功用例分别经 CLI、模拟注册表清单的 `publishConfig` 及两者冲突时的 CLI 选择文件。另两组错误包名均在写入前拒绝。比较退出、双流、文件、请求顺序、全部正文及包和证明附件，仅按现有规则校验和归一化缓存写入时间，保留对应原始记录。

**安装专项实跑。** [目录链接、孤立锁项与工作区](../scripts/check_install_orphans.py)针对 `install.js` 第 6、17、45–49、51–65 项，用 22 组临时项目跑了 30 对命令。其中 8 组在安装后继续用同一目录执行 `install-scripts ls`。同一候选连续三轮一致。检查退出状态、两路输出、文件树、权限、软链和回环请求。文本摘要的耗时单独检验，原文保存在 `.lake/build/install-orphans-raw/`。这条记录只涵盖该专项，完整命令回归仍以候选提交上的默认差分为准。

[来源、补全与原生构建](../scripts/check_install_native.py)针对 `install.js` 第 14、18、29、31–35 和 37–40 项。前三项离线，后九项分别使用原始无根脚本布局和带事件记录的根脚本，另检查 16 组全局前缀条件，共 37 对命令。归档和模拟 `node-gyp` 都是自建夹具。第 33 项与原版一样预置 `prefix/lib/node_modules`，不能揭示首次全局安装时父目录缺失的问题。补充回归发现修复前有 11 对不一致，均在附加前缀组，涉及目录创建、参数错误顺序和请求发出时机。修复后使用同一个主树二进制复测上述两个专项，67 对一致。该次二进制的 SHA-256 前缀为 `869c2df91f60`。

## 核对方法

需要与[上游地图](UPSTREAM.md#上游测试入口)相同的本地开发依赖和仅回环网络支持。临时项目使用仓库外的独立目录。若默认临时目录的上级含有项目标记，请先将 `TMPDIR` 设为可写的独立绝对路径。`.lake/build` 只用于保存构建产物和报告。先在 vnpm 根目录执行单测和静态链接检查。静态检查从只读 Git 对象核对原测文件集合和已登记编号的摘要，检查分片结构、重复编号及链接。该检查不运行 npm。

```sh
python3 scripts/test_root_ledger.py
python3 scripts/root_ledger.py --links
```

完整核对从独立导出的原版生成新报告。保留命令返回值、两路原始输出、TAP 摘要和入口版本。下列命令遇到上游失败就退出。输出路径必须尚不存在，避免覆盖之前的证据。

```sh
set -eu
mkdir -p .lake/build
run=$(mktemp -d .lake/build/root-ledger.XXXXXXXX)
git --no-optional-locks rev-parse HEAD > "$run/vnpm-revision"
status=0
bash scripts/loopback.sh python3 scripts/upstream.py test > "$run/root.tap" 2> "$run/root.stderr" || status=$?
printf '%s\n' "$status" > "$run/status"
test "$status" -eq 0
python3 scripts/root_ledger.py --tap "$run/root.tap" --index "$run/index.json"
python3 scripts/root_ledger.py --tap "$run/root.tap" --report "$run/ledger.json"
```

`--index` 仅从原版生成索引。`--report` 逐项检查索引与证据的对应关系，合并缺口说明和代码位置。缺行、多余行、跨分片重号、跳过条目未标作平台条件、路径越出仓库或锚点无效都会失败。只运行原版不会改变任何分片的分类。

分片或测试代码变更后重新生成报告。用以下命令复算上表，并独立显示文件根结果。原始 TAP 的 SHA-256 包含耗时和调度顺序，仅用于辨认该次输出。

```sh
python3 - "$run/ledger.json" <<'PY'
import json, sys
from pathlib import Path
report = json.loads(Path(sys.argv[1]).read_bytes())
dist = report["named_distribution"]
keys = ["differential", "model", "gap", "difference", "platform", "reference"]
for name, row in [*dist["shards"].items(), ("A4", dist["A4"]), ("B1", dist["B1"])]:
    print(name, row["files"], row["named"], row["groups"], *(row["kinds"].get(k, 0) for k in keys))
print(report["mappings"])
print(report["reference_counts"], report["tap_sha256"])
PY
```

完整报告的 `follow_up` 对 `gap`、`difference` 和 `platform` 分别按文件排列，条目多的在前。每条记录都能在 `ledger` 中找到输入范围、实际差异或缺失断言。参数化样例可能共享同一根因，排期时应按原因合并。`platform` 还可能包括需要其他系统复核的行为，原版实际跳过的条数以 `reference_counts.skipped` 为准。

## 证据口径

每份分片是 JSON 数组。每组填写原测文件 `file`、非空编号列表 `ids` 或 `direct`、类别 `kind`、证据 `evidence` 和具体说明 `note`。只把断言范围和局限相同的项目放入同一组。报告将分组展开为单项，保留分片名和组序号。

| 分类 | 含义 |
| --- | --- |
| `differential` | 已定位到双实现的行为比较，按说明复查输入、输出和副作用 |
| `model` | 已定位到对应性质的单测或证明，需连同实现调用关系审查 |
| `reference` | 原版专有检查、测试容器或仅有原版依据 |
| `gap` | 还缺等强断言、只覆盖部分输入或需进一步复核 |
| `platform` | 存在平台条件，保留原测跳过及实际所需平台 |
| `difference` | 有明确行为差异，记录复现条件和影响 |

链接采用仓库相对路径，可加 `#名称` 或 `#L起始行-L结束行`。Python 锚点核对语法树中的定义或赋值，Lean 和 JS 锚点滤去常见注释和引号字符串后匹配符号文字，允许指向使用该函数的测试。链接可达只能说明位置有效。仍须人工检查参数、异常、快照、文件、事件和请求断言是否等强。分类计数不能当作 vnpm 通过率。

## 如何发现漂移

索引器核对固定版本驱动的 TAP 13 子集，包括声明与关闭标题、编号连续性、每层计划、文件集合、失败、跳过、覆盖表范围和逐行指标。结构摘要包括固定上游提交、文件内具名及匿名子测试、断言文本与顺序。文件按路径索引，耗时不参与语义摘要。唯一单独处理的并发区域是 `test/lib/commands/deprecate.js` 的 `completion`，前四个请求在同一个 `Promise.all` 等待，复核时观察到三种返回次序。仅这四个断言在计算结构摘要时按文本排序，保留每项的完整内容与次数。原始 TAP 和展开报告均保留实际返回次序。

固定提交或测试输出变化时，先对照新旧原始报告、原测源码和现有分片，尤其检查同名项、动态参数和跳过条件。若新增或移动节点，须重新审阅对应文件的映射。禁止只替换摘要以消除失败。Windows 与 macOS 采用各自的实际报告复核，不能把这份 Linux 快照直接外推到其他平台。
