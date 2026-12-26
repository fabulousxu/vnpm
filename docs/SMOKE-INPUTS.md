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

## 后续验收

需要获准使用的离线元数据及归档快照，补齐直接与传递依赖，再验证回环服务。锁中两个 `esbuild` 位置和一个 `fsevents` 位置标有 `hasInstallScript`，需要独立审阅执行边界。不能通过执行未审阅脚本、修改原断言或以合成安装结果替代原测来关闭此项。

真实验收继续通过 [smoke.py](../scripts/smoke.py) 在隔离网络中分别运行原版、开发版和打包版，保留七份原测试的断言、输出和退出状态。详见[原测记录](UPSTREAM.md#p1113e-迁移安装回归与第二次冒烟复查)。
