# 工作区原测加载清单

上游固定提交 `7acc37758c66bd6c7fb04d80e21b61c2e886a71a`。12 个产品工作区共 101 份原测、35 份快照。按原测进程分组有 592 次预期加载记录，含 libnpmdiff 单独转接的 pacote。mock-registry 自身的构造器加载、补测和树夹具复测单独核验。

在 vnpm 根运行 `python3 scripts/check_workspace_routes.py`。脚本从固定 Git 对象读取 workspaces 下的 test 和 tap-snapshots，夹具目录由现有驱动另验。核对 TAP 计划、文件集合、适配入口、默认差分传参及本表。需更新时先审阅路由再加 `--write`。这项静态检查不执行 npm 或 vnpm。

## 实测证据

1. [库驱动](../scripts/api_tap.py)和 [Arborist 驱动](../scripts/api_arb_tap.py)在临时导出中运行原测。全部既有检查通过后，[加载核对](../scripts/check_workspace_routes.py)检查本次顶层 TAP 的名称、计划、编号与结果，再按原测核对导入记录。测试与快照的摘要须匹配固定版本。每包写入独立的 `.lake/build/differential/routes-*.json`，路径随该次运行打印。不能合并不同批次的旧报告来判断本轮是否通过。
2. [转接器](../scripts/js/api-tap.cjs)按来源进程、模块路径及 mock 机制选择目标。[配置库](../scripts/js/config-tap.cjs)和[执行库](../scripts/js/exec-tap.cjs)有专门的解析规则。导入次序按单个文件核验，同一文件的连续相同目标合并显示。快照列表示上游有对应文件，并不表示每次运行均执行了其中每条断言。
3. Arborist 有 9 份镜像、7 份按进程核对公共方法语句次数。另有 4 份[树消费复测](../scripts/api_arb_trees.py)，首次保留原版夹具加载器，复测用 vnpm 生成树并核对实际命中。JS 入口已加载不能推出每一条路径都经过 Lean。行为和导出证据见[工作区接口](WORKSPACES.md)。

## arborist

普通入口直接转接。镜像保留原件字节及相对目录，拒绝回退到原版 lib。

原测相对于 `workspaces/arborist/`。

| 原测 | vnpm 目标，按记录顺序 | 快照 | 额外核对或边界 |
| --- | --- | --- | --- |
| `test/add-rm-pkg-deps.js` | [`add-rm-pkg-deps.js`](../workspaces/arborist/lib/add-rm-pkg-deps.js) | — | — |
| `test/arborist/audit.js` | [`arborist/index.js`](../workspaces/arborist/lib/arborist/index.js) | 有 | — |
| `test/arborist/build-ideal-tree.js` | [`index.js`](../workspaces/arborist/lib/index.js) | 有 | pacote.extract 注入，逐行核对嵌套 TAP |
| `test/arborist/deduper.js` | [`index.js`](../workspaces/arborist/lib/index.js) | 有 | — |
| `test/arborist/index.js` | [`edge.js`](../workspaces/arborist/lib/edge.js) → [`node.js`](../workspaces/arborist/lib/node.js) → [`link.js`](../workspaces/arborist/lib/link.js) → [`arborist/index.js`](../workspaces/arborist/lib/arborist/index.js) | — | 按进程核对 4 次调用 |
| `test/arborist/load-actual.js` | [`arborist/index.js`](../workspaces/arborist/lib/arborist/index.js) → [`node.js`](../workspaces/arborist/lib/node.js) → [`shrinkwrap.js`](../workspaces/arborist/lib/shrinkwrap.js) → [`arborist/index.js`](../workspaces/arborist/lib/arborist/index.js) | 有 | tree-check 注入 |
| `test/arborist/load-virtual.js` | [`arborist/index.js`](../workspaces/arborist/lib/arborist/index.js) → [`shrinkwrap.js`](../workspaces/arborist/lib/shrinkwrap.js) → [`node.js`](../workspaces/arborist/lib/node.js) | 有 | — |
| `test/arborist/package-extensions.js` | [`index.js`](../workspaces/arborist/lib/index.js) → [`package-extensions.js`](../workspaces/arborist/lib/package-extensions.js) | — | 按进程核对 10 次调用 |
| `test/arborist/pruner.js` | [`index.js`](../workspaces/arborist/lib/index.js) | 有 | — |
| `test/arborist/rebuild.js` | [`index.js`](../workspaces/arborist/lib/index.js) → [`relpath.js`](../workspaces/arborist/lib/relpath.js) → [`arborist/index.js`](../workspaces/arborist/lib/arborist/index.js) ×35 → [`retire-path.js`](../workspaces/arborist/lib/retire-path.js) → [`arborist/index.js`](../workspaces/arborist/lib/arborist/index.js) → [`retire-path.js`](../workspaces/arborist/lib/retire-path.js) → [`arborist/index.js`](../workspaces/arborist/lib/arborist/index.js) → [`retire-path.js`](../workspaces/arborist/lib/retire-path.js) → [`arborist/index.js`](../workspaces/arborist/lib/arborist/index.js) ×17 → [`retire-path.js`](../workspaces/arborist/lib/retire-path.js) → [`arborist/index.js`](../workspaces/arborist/lib/arborist/index.js) ×9 | 有 | 脚本及归档回调，逐行核对嵌套 TAP |
| `test/arborist/reify-npm-extension.js` | [`index.js`](../workspaces/arborist/lib/index.js) → [`npm-extension.js`](../workspaces/arborist/lib/npm-extension.js) | — | 按进程核对 22 次调用 |
| `test/arborist/reify-package-extensions.js` | [`index.js`](../workspaces/arborist/lib/index.js) → [`package-extensions.js`](../workspaces/arborist/lib/package-extensions.js) | — | 按进程核对 15 次调用 |
| `test/arborist/reify-patch.js` | [`index.js`](../workspaces/arborist/lib/index.js) → [`arborist/index.js`](../workspaces/arborist/lib/arborist/index.js) | — | run-script 注入 |
| `test/arborist/reify.js` | [`signal-handling.js`](../workspaces/arborist/lib/signal-handling.js) → [`index.js`](../workspaces/arborist/lib/index.js) → [`arborist/index.js`](../workspaces/arborist/lib/arborist/index.js) → [`signal-handling.js`](../workspaces/arborist/lib/signal-handling.js) → [`arborist/index.js`](../workspaces/arborist/lib/arborist/index.js) → [`index.js`](../workspaces/arborist/lib/index.js) ×12 → [`shrinkwrap.js`](../workspaces/arborist/lib/shrinkwrap.js) ×3 → [`index.js`](../workspaces/arborist/lib/index.js) | 有 | 归档和文件回调，逐行核对嵌套 TAP |
| `test/arborist/validate-path.js` | [`arborist/index.js`](../workspaces/arborist/lib/arborist/index.js) | — | — |
| `test/audit-report.js` | [`audit-report.js`](../workspaces/arborist/lib/audit-report.js) → [`node.js`](../workspaces/arborist/lib/node.js) → [`index.js`](../workspaces/arborist/lib/index.js) | 有 | — |
| `test/calc-dep-flags.js` | [`calc-dep-flags.js`](../workspaces/arborist/lib/calc-dep-flags.js) → [`node.js`](../workspaces/arborist/lib/node.js) → [`link.js`](../workspaces/arborist/lib/link.js) | 有 | — |
| `test/can-place-dep.js` | [`can-place-dep.js`](../workspaces/arborist/lib/can-place-dep.js) → [`node.js`](../workspaces/arborist/lib/node.js) | 有 | — |
| `test/case-insensitive-map.js` | [`case-insensitive-map.js`](../workspaces/arborist/lib/case-insensitive-map.js) | — | — |
| `test/consistent-resolve.js` | [`consistent-resolve.js`](../workspaces/arborist/lib/consistent-resolve.js) | — | — |
| `test/debug.js` | [`debug.js`](../workspaces/arborist/lib/debug.js) ×8 | — | 镜像 |
| `test/deepest-nesting-target.js` | [`node.js`](../workspaces/arborist/lib/node.js) → [`link.js`](../workspaces/arborist/lib/link.js) → [`deepest-nesting-target.js`](../workspaces/arborist/lib/deepest-nesting-target.js) | — | — |
| `test/dep-valid.js` | [`dep-valid.js`](../workspaces/arborist/lib/dep-valid.js) | — | — |
| `test/diff.js` | [`diff.js`](../workspaces/arborist/lib/diff.js) → [`node.js`](../workspaces/arborist/lib/node.js) → [`link.js`](../workspaces/arborist/lib/link.js) | 有 | 原版树与 vnpm 树分跑 |
| `test/edge.js` | [`edge.js`](../workspaces/arborist/lib/edge.js) → [`override-set.js`](../workspaces/arborist/lib/override-set.js) → [`node.js`](../workspaces/arborist/lib/node.js) | 有 | — |
| `test/from-path.js` | [`from-path.js`](../workspaces/arborist/lib/from-path.js) | — | — |
| `test/gather-dep-set.js` | [`gather-dep-set.js`](../workspaces/arborist/lib/gather-dep-set.js) → [`node.js`](../workspaces/arborist/lib/node.js) | 有 | — |
| `test/get-workspace-nodes.js` | [`arborist/index.js`](../workspaces/arborist/lib/arborist/index.js) | — | 按进程核对 4 次调用 |
| `test/index.js` | [`index.js`](../workspaces/arborist/lib/index.js) → [`arborist/index.js`](../workspaces/arborist/lib/arborist/index.js) → [`node.js`](../workspaces/arborist/lib/node.js) → [`link.js`](../workspaces/arborist/lib/link.js) → [`edge.js`](../workspaces/arborist/lib/edge.js) → [`shrinkwrap.js`](../workspaces/arborist/lib/shrinkwrap.js) | — | 镜像 |
| `test/install-scripts.js` | [`install-scripts.js`](../workspaces/arborist/lib/install-scripts.js) ×24 | — | 镜像 |
| `test/inventory.js` | [`inventory.js`](../workspaces/arborist/lib/inventory.js) ×2 | — | 镜像 |
| `test/isolated-mode.js` | [`arborist/index.js`](../workspaces/arborist/lib/arborist/index.js) | — | 按进程核对 88 次调用，逐行核对嵌套 TAP |
| `test/link.js` | [`link.js`](../workspaces/arborist/lib/link.js) → [`node.js`](../workspaces/arborist/lib/node.js) → [`shrinkwrap.js`](../workspaces/arborist/lib/shrinkwrap.js) | 有 | — |
| `test/node.js` | [`node.js`](../workspaces/arborist/lib/node.js) → [`override-set.js`](../workspaces/arborist/lib/override-set.js) → [`link.js`](../workspaces/arborist/lib/link.js) → [`shrinkwrap.js`](../workspaces/arborist/lib/shrinkwrap.js) → [`tree-check.js`](../workspaces/arborist/lib/tree-check.js) → [`node.js`](../workspaces/arborist/lib/node.js) → [`link.js`](../workspaces/arborist/lib/link.js) → [`node.js`](../workspaces/arborist/lib/node.js) | 有 | 镜像 |
| `test/npm-extension.js` | [`npm-extension.js`](../workspaces/arborist/lib/npm-extension.js) ×2 | — | — |
| `test/optional-set.js` | [`optional-set.js`](../workspaces/arborist/lib/optional-set.js) → [`calc-dep-flags.js`](../workspaces/arborist/lib/calc-dep-flags.js) → [`node.js`](../workspaces/arborist/lib/node.js) | — | — |
| `test/override-set.js` | [`override-set.js`](../workspaces/arborist/lib/override-set.js) | — | — |
| `test/package-extensions.js` | [`package-extensions.js`](../workspaces/arborist/lib/package-extensions.js) ×2 | — | — |
| `test/patch.js` | [`patch.js`](../workspaces/arborist/lib/patch.js) | — | — |
| `test/patched-dependencies-resolve.js` | [`arborist/index.js`](../workspaces/arborist/lib/arborist/index.js) | — | 按进程核对 14 次调用 |
| `test/patched-dependencies.js` | [`patched-dependencies.js`](../workspaces/arborist/lib/patched-dependencies.js) | — | — |
| `test/peer-entry-sets.js` | [`peer-entry-sets.js`](../workspaces/arborist/lib/peer-entry-sets.js) → [`node.js`](../workspaces/arborist/lib/node.js) | 有 | — |
| `test/place-dep.js` | [`place-dep.js`](../workspaces/arborist/lib/place-dep.js) → [`can-place-dep.js`](../workspaces/arborist/lib/can-place-dep.js) → [`node.js`](../workspaces/arborist/lib/node.js) → [`link.js`](../workspaces/arborist/lib/link.js) → [`override-set.js`](../workspaces/arborist/lib/override-set.js) | 有 | — |
| `test/printable.js` | [`node.js`](../workspaces/arborist/lib/node.js) → [`link.js`](../workspaces/arborist/lib/link.js) → [`edge.js`](../workspaces/arborist/lib/edge.js) → [`printable.js`](../workspaces/arborist/lib/printable.js) | 有 | — |
| `test/query-selector-all.js` | [`query-selector-all.js`](../workspaces/arborist/lib/query-selector-all.js) | — | 原版树与 vnpm 树分跑 |
| `test/registry-resolved.js` | [`node.js`](../workspaces/arborist/lib/node.js) → [`registry-package-name.js`](../workspaces/arborist/lib/registry-package-name.js) → [`registry-resolved.js`](../workspaces/arborist/lib/registry-resolved.js) | — | — |
| `test/release-age-exclude.js` | [`release-age-exclude.js`](../workspaces/arborist/lib/release-age-exclude.js) | — | — |
| `test/relpath.js` | [`relpath.js`](../workspaces/arborist/lib/relpath.js) | — | — |
| `test/retire-path.js` | [`retire-path.js`](../workspaces/arborist/lib/retire-path.js) | — | — |
| `test/script-allowed.js` | [`script-allowed.js`](../workspaces/arborist/lib/script-allowed.js) ×2 → [`isolated-classes.js`](../workspaces/arborist/lib/isolated-classes.js) | — | 镜像 |
| `test/shrinkwrap.js` | [`shrinkwrap.js`](../workspaces/arborist/lib/shrinkwrap.js) → [`node.js`](../workspaces/arborist/lib/node.js) → [`link.js`](../workspaces/arborist/lib/link.js) → [`calc-dep-flags.js`](../workspaces/arborist/lib/calc-dep-flags.js) → [`yarn-lock.js`](../workspaces/arborist/lib/yarn-lock.js) | 有 | 原版树与 vnpm 树分跑 |
| `test/signal-handling.js` | [`signal-handling.js`](../workspaces/arborist/lib/signal-handling.js) | — | — |
| `test/signals.js` | [`signals.js`](../workspaces/arborist/lib/signals.js) ×3 | 有 | 镜像 |
| `test/spec-from-lock.js` | [`spec-from-lock.js`](../workspaces/arborist/lib/spec-from-lock.js) | 有 | — |
| `test/tracker.js` | [`tracker.js`](../workspaces/arborist/lib/tracker.js) | — | — |
| `test/tree-check.js` | [`tree-check.js`](../workspaces/arborist/lib/tree-check.js) → [`node.js`](../workspaces/arborist/lib/node.js) → [`link.js`](../workspaces/arborist/lib/link.js) → [`edge.js`](../workspaces/arborist/lib/edge.js) → [`tree-check.js`](../workspaces/arborist/lib/tree-check.js) | — | 镜像 |
| `test/unreviewed-scripts.js` | [`unreviewed-scripts.js`](../workspaces/arborist/lib/unreviewed-scripts.js) ×2 | — | 镜像 |
| `test/version-from-tgz.js` | [`version-from-tgz.js`](../workspaces/arborist/lib/version-from-tgz.js) | — | — |
| `test/vuln.js` | [`vuln.js`](../workspaces/arborist/lib/vuln.js) → [`node.js`](../workspaces/arborist/lib/node.js) → [`link.js`](../workspaces/arborist/lib/link.js) → [`edge.js`](../workspaces/arborist/lib/edge.js) | 有 | — |
| `test/yarn-lock.js` | [`yarn-lock.js`](../workspaces/arborist/lib/yarn-lock.js) → [`node.js`](../workspaces/arborist/lib/node.js) | 有 | 原版树与 vnpm 树分跑 |

## config

按已解析的 lib 路径转接，ci-info 映射到适配层。测试与实现共享核对过的 node-gyp。

原测相对于 `workspaces/config/`。

| 原测 | vnpm 目标，按记录顺序 | 快照 | 额外核对或边界 |
| --- | --- | --- | --- |
| `test/definitions/definition.js` | [`definitions/definition.js`](../workspaces/config/lib/definitions/definition.js) | 有 | — |
| `test/definitions/definitions.js` | [`definitions/definitions.js`](../workspaces/config/lib/definitions/definitions.js) ×173 | — | — |
| `test/definitions/index.js` | [`definitions/index.js`](../workspaces/config/lib/definitions/index.js) | — | — |
| `test/env-replace.js` | [`env-replace.js`](../workspaces/config/lib/env-replace.js) | — | — |
| `test/extension-file.js` | [`index.js`](../workspaces/config/lib/index.js) → [`definitions/index.js`](../workspaces/config/lib/definitions/index.js) | — | — |
| `test/index.js` | [`definitions/definition.js`](../workspaces/config/lib/definitions/definition.js) → [`definitions/index.js`](../workspaces/config/lib/definitions/index.js) → [`index.js`](../workspaces/config/lib/index.js) ×2 | 有 | — |
| `test/nerf-dart.js` | [`nerf-dart.js`](../workspaces/config/lib/nerf-dart.js) | — | — |
| `test/parse-field.js` | [`parse-field.js`](../workspaces/config/lib/parse-field.js) → [`definitions/definitions.js`](../workspaces/config/lib/definitions/definitions.js) | — | — |
| `test/set-envs.js` | [`set-envs.js`](../workspaces/config/lib/set-envs.js) → [`definitions/index.js`](../workspaces/config/lib/definitions/index.js) ×6 | — | — |
| `test/type-defs.js` | [`type-defs.js`](../workspaces/config/lib/type-defs.js) | — | — |
| `test/type-description.js` | [`type-description.js`](../workspaces/config/lib/type-description.js) → [`definitions/definitions.js`](../workspaces/config/lib/definitions/definitions.js) | 有 | — |

## libnpmaccess

七个方法经同一入口，原测使用 mock-registry。

原测相对于 `workspaces/libnpmaccess/`。

| 原测 | vnpm 目标，按记录顺序 | 快照 | 额外核对或边界 |
| --- | --- | --- | --- |
| `test/index.js` | [`index.js`](../workspaces/libnpmaccess/lib/index.js) | — | — |

## libnpmdiff

区分 tarball 的 pacote 替身和 untar 的原版夹具读取。

原测相对于 `workspaces/libnpmdiff/`。

| 原测 | vnpm 目标，按记录顺序 | 快照 | 额外核对或边界 |
| --- | --- | --- | --- |
| `test/format-diff.js` | [`format-diff.js`](../workspaces/libnpmdiff/lib/format-diff.js) | 有 | — |
| `test/index.js` | [`index.js`](../workspaces/libnpmdiff/lib/index.js) | 有 | — |
| `test/should-print-patch.js` | [`should-print-patch.js`](../workspaces/libnpmdiff/lib/should-print-patch.js) | — | — |
| `test/tarball.js` | [`diff-fetch.cjs`](../workspaces/diff-fetch.cjs) → [`tarball.js`](../workspaces/libnpmdiff/lib/tarball.js) | — | 另接 pacote |
| `test/untar.js` | [`untar.js`](../workspaces/libnpmdiff/lib/untar.js) | 有 | 原版 pacote 读夹具 |

## libnpmexec

同时处理 setup 夹具和测试本身的 t.mock，保留原测试单独加载的外部执行器。

原测相对于 `workspaces/libnpmexec/`。

| 原测 | vnpm 目标，按记录顺序 | 快照 | 额外核对或边界 |
| --- | --- | --- | --- |
| `test/file-exists.js` | [`file-exists.js`](../workspaces/libnpmexec/lib/file-exists.js) | — | — |
| `test/get-bin-from-manifest.js` | [`get-bin-from-manifest.js`](../workspaces/libnpmexec/lib/get-bin-from-manifest.js) | — | — |
| `test/index.js` | [`index.js`](../workspaces/libnpmexec/lib/index.js) | — | setup |
| `test/local.js` | [`index.js`](../workspaces/libnpmexec/lib/index.js) ×19 | — | setup |
| `test/prompt.js` | [`index.js`](../workspaces/libnpmexec/lib/index.js) ×12 | — | setup 与 chdir |
| `test/registry.js` | [`index.js`](../workspaces/libnpmexec/lib/index.js) ×35 | — | setup |
| `test/run-script.js` | [`run-script.js`](../workspaces/libnpmexec/lib/run-script.js) ×27 | 有 | 保留原测的外部 runner |
| `test/strict-allow-scripts-preflight.js` | [`strict-allow-scripts-preflight.js`](../workspaces/libnpmexec/lib/strict-allow-scripts-preflight.js) | — | — |
| `test/with-lock.js` | [`with-lock.js`](../workspaces/libnpmexec/lib/with-lock.js) | — | — |

## libnpmfund

原测通过 index 取得函数，入口加载记录无法区分每个函数的调用次数。

原测相对于 `workspaces/libnpmfund/`。

| 原测 | vnpm 目标，按记录顺序 | 快照 | 额外核对或边界 |
| --- | --- | --- | --- |
| `test/index.js` | [`index.js`](../workspaces/libnpmfund/lib/index.js) | — | — |

## libnpmorg

保留原测的 tnock 请求替身。

原测相对于 `workspaces/libnpmorg/`。

| 原测 | vnpm 目标，按记录顺序 | 快照 | 额外核对或边界 |
| --- | --- | --- | --- |
| `test/index.js` | [`index.js`](../workspaces/libnpmorg/lib/index.js) | — | — |

## libnpmpack

保留 tnock 和本地 Git 夹具，签名材料取自固定导出。

原测相对于 `workspaces/libnpmpack/`。

| 原测 | vnpm 目标，按记录顺序 | 快照 | 额外核对或边界 |
| --- | --- | --- | --- |
| `test/index.js` | [`index.js`](../workspaces/libnpmpack/lib/index.js) | — | — |

## libnpmpublish

将 sigstore 与 proc-log 的 mock 键指向对应适配文件，保留原测模拟服务。

原测相对于 `workspaces/libnpmpublish/`。

| 原测 | vnpm 目标，按记录顺序 | 快照 | 额外核对或边界 |
| --- | --- | --- | --- |
| `test/publish.js` | [`index.js`](../workspaces/libnpmpublish/lib/index.js) ×16 → [`provenance.js`](../workspaces/libnpmpublish/lib/provenance.js) → [`index.js`](../workspaces/libnpmpublish/lib/index.js) ×12 | — | — |
| `test/unpublish.js` | [`index.js`](../workspaces/libnpmpublish/lib/index.js) | — | — |

## libnpmsearch

tnock 配合搜索接口。返回流、错误和中断另见工作区专项。

原测相对于 `workspaces/libnpmsearch/`。

| 原测 | vnpm 目标，按记录顺序 | 快照 | 额外核对或边界 |
| --- | --- | --- | --- |
| `test/index.js` | [`index.js`](../workspaces/libnpmsearch/lib/index.js) | — | — |

## libnpmteam

保留原测的 tnock 请求替身。

原测相对于 `workspaces/libnpmteam/`。

| 原测 | vnpm 目标，按记录顺序 | 快照 | 额外核对或边界 |
| --- | --- | --- | --- |
| `test/index.js` | [`index.js`](../workspaces/libnpmteam/lib/index.js) | — | — |

## libnpmversion

require-inject 的 Git、脚本及日志键映射到适配层，同时校验覆盖率映射。

原测相对于 `workspaces/libnpmversion/`。

| 原测 | vnpm 目标，按记录顺序 | 快照 | 额外核对或边界 |
| --- | --- | --- | --- |
| `test/commit.js` | [`commit.js`](../workspaces/libnpmversion/lib/commit.js) | 有 | — |
| `test/enforce-clean.js` | [`enforce-clean.js`](../workspaces/libnpmversion/lib/enforce-clean.js) | — | — |
| `test/index.js` | [`index.js`](../workspaces/libnpmversion/lib/index.js) | 有 | — |
| `test/read-json.js` | [`read-json.js`](../workspaces/libnpmversion/lib/read-json.js) | 有 | — |
| `test/retrieve-tag.js` | [`retrieve-tag.js`](../workspaces/libnpmversion/lib/retrieve-tag.js) | — | — |
| `test/tag.js` | [`tag.js`](../workspaces/libnpmversion/lib/tag.js) | 有 | — |
| `test/version.js` | [`version.js`](../workspaces/libnpmversion/lib/version.js) ×2 | — | — |
| `test/write-json.js` | [`write-json.js`](../workspaces/libnpmversion/lib/write-json.js) | — | — |

## 业务决策和运行时边界

- [Edge.spec](../workspaces/arborist/lib/edge.js) 按 [Lean 决策树](../Vnpm/Api/ArbEdge.lean)选择覆盖值、星号、同名和 `$` 引用的分支，确定依赖组优先级及根包到当前包的回退。JS 仍负责读取活对象并传递异常。[专项对照](../scripts/js/arb-edge-spec.cjs)记录多次 getter 的先后。
- [OverrideSet](../workspaces/arborist/lib/override-set.js) 由 [Lean](../Vnpm/Api/ArbOverrides.lean)决定规则的匹配条件、来源解释、可见性、结构比较和冲突选择。JS 依次读取 Lean 选定的字段，保留迭代器、对象身份和递归调用的原始返回值。参见[选择轨迹](../scripts/js/arb-override-select.cjs)与[对象和回调](../scripts/js/arb-overrides.cjs)。
- [保存清单](../workspaces/arb-reify-save.cjs) 按 [Lean](../Vnpm/Api/ArbReifySave.lean)生成的分组计划依次执行请求。全量更新独占一组。其余情况先应用新增包，再读取当时的更新名称，最后合入显式请求的来源。Lean 依次安排来源选择、版本范围、依赖组赋值和保存时的字段读取。显式保存分别读取 `saveType` 决定分支、赋值目标和清理条件，后一次读取失败保留已发生的内存修改。JS 负责读取活对象、保留对象身份、遍历边、就地赋值及文件 I/O。[保存专项](../scripts/js/arb-reify-save.cjs)核对动态读序、中断和写盘结果。
