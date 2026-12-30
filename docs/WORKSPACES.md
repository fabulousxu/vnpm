# 工作区公开接口核对

参考 npm 提交 `7acc37758c66bd6c7fb04d80e21b61c2e886a71a`。运行 `python3 scripts/check_workspace_api.py` 复查。实现或上游版本变更后人工核对映射，再用 `--write` 生成本页。

检查在独立导出中加载每个包的 main，枚举字符串命名的自有属性、静态方法、访问器和项目原型成员。原型链到 Node EventEmitter、Object 或 Function 为止。排除标准函数元数据、构造器、符号键、运行时实例字段、深层导入和类型声明。Arborist.Arborist 与包入口是同一构造器，另有身份断言。

独立的[入口对照](../scripts/js/workspace-exports.cjs)在两个进程中分别加载原版与 vnpm，核对 12 个工作区及其直接导出函数的 462 项属性描述。按导出和原型层分别计数，包含标准函数元数据、构造器、全局与内建符号、访问器、成员顺序、函数类型、名称、参数个数和同一包内的引用关系。重复加载与直接加载 main 须返回同一对象。两端包名和入口一致，vnpm 的开发包必须为私有包且版本与 lakefile.toml 一致。

非全局的本地符号、闭包内容、实例字段及方法运行结果不能通过导出表判断。调用、错误、对象状态、事件及流行为按下列独立套件验证。CLI 通过数与 JS 接口兼容数分开记录。

| 工作区包 | 对应行为和源码 | 差分入口 |
|---|---|---|
| `@npmcli/arborist@10.0.5` | 构造器、事件、依赖树、放置、安装、去重和报告。 [Runtime/Actual](../Vnpm/Runtime/Actual.lean)、[Runtime/Virtual](../Vnpm/Runtime/Virtual.lean)、[Resolver/Ideal](../Vnpm/Resolver/Ideal.lean)、[Resolver/Place](../Vnpm/Resolver/Place.lean)、[Runtime/Unpack](../Vnpm/Runtime/Unpack.lean)、[Api/ArbConstructor](../Vnpm/Api/ArbConstructor.lean)、[Api/ArbActual](../Vnpm/Api/ArbActual.lean)、[Api/ArbVirtual](../Vnpm/Api/ArbVirtual.lean)、[Api/ArbIdealEntry](../Vnpm/Api/ArbIdealEntry.lean)、[Api/ArbReifyEntry](../Vnpm/Api/ArbReifyEntry.lean)、[Api/ArbDedupe](../Vnpm/Api/ArbDedupe.lean)、[Api/ArbAudit](../Vnpm/Api/ArbAudit.lean)、[Api/ArbTracker](../Vnpm/Api/ArbTracker.lean) | [actual](../scripts/check_actual.py)、[ideal](../scripts/check_ideal.py)、[solve](../scripts/check_solve.py)、[reify](../scripts/check_reify.py)、[api_arb](../scripts/check_api_arb.py) |
| `@npmcli/config@11.2.1` | 配置对象、分层加载、校验和凭据、保存、类型与 191 个内置定义。 [Runtime/Config](../Vnpm/Runtime/Config.lean)、[Config/Layers](../Vnpm/Config/Layers.lean)、[Config/Auth](../Vnpm/Config/Auth.lean)、[Commands/Config](../Vnpm/Commands/Config.lean)、[Api/ConfigStore](../Vnpm/Api/ConfigStore.lean)、[Api/ConfigLoad](../Vnpm/Api/ConfigLoad.lean)、[Api/ConfigSave](../Vnpm/Api/ConfigSave.lean)、[Api/ConfigCredential](../Vnpm/Api/ConfigCredential.lean)、[Api/ConfigCatalog](../Vnpm/Api/ConfigCatalog.lean)、[Api/ConfigProjection](../Vnpm/Api/ConfigProjection.lean)、[Api/ConfigSelection](../Vnpm/Api/ConfigSelection.lean) | [config](../scripts/check_config.py)、[options](../scripts/check_options.py)、[api_config](../scripts/check_api_config.py) |
| `libnpmaccess@11.0.0` | 七个权限库方法、查询回退、可见性、MFA、团队权限。 [Registry/Access](../Vnpm/Registry/Access.lean)、[Commands/Access](../Vnpm/Commands/Access.lean)、[Api/Access](../Vnpm/Api/Access.lean)、[Api/Transport](../Vnpm/Api/Transport.lean)、[Api/HttpReply](../Vnpm/Api/HttpReply.lean) | [access](../scripts/check_access.py)、[api_membership](../scripts/check_api_membership.py)、[api_registry](../scripts/check_api_registry.py) |
| `libnpmdiff@9.0.5` | 异步比较入口、来源与授权、安装槽、归档对、文件筛选和补丁文本。 [Runtime/Diff](../Vnpm/Runtime/Diff.lean)、[Commands/Diff](../Vnpm/Commands/Diff.lean)、[Api/DiffSource](../Vnpm/Api/DiffSource.lean)、[Runtime/DiffInstalled](../Vnpm/Runtime/DiffInstalled.lean)、[Api/DiffFiles](../Vnpm/Api/DiffFiles.lean)、[Api/DiffCompare](../Vnpm/Api/DiffCompare.lean)、[Api/DiffFormat](../Vnpm/Api/DiffFormat.lean) | [diff](../scripts/check_diff.py)、[diff_files](../scripts/check_diff_files.py)、[diff_cli](../scripts/check_diff_cli.py)、[api_diff](../scripts/check_api_diff.py) |
| `libnpmexec@11.0.6` | 异步执行入口、命令与来源、交互、锁与缓存安装、脚本预检和进程结果。 [Runtime/Exec](../Vnpm/Runtime/Exec.lean)、[Runtime/ExecInstall](../Vnpm/Runtime/ExecInstall.lean)、[Commands/Exec](../Vnpm/Commands/Exec.lean)、[Api/ExecLookup](../Vnpm/Api/ExecLookup.lean)、[Api/ExecPolicy](../Vnpm/Api/ExecPolicy.lean)、[Api/ExecRun](../Vnpm/Api/ExecRun.lean)、[Api/ExecLock](../Vnpm/Api/ExecLock.lean)、[Api/ExecMatch](../Vnpm/Api/ExecMatch.lean)、[Api/ExecSearch](../Vnpm/Api/ExecSearch.lean)、[Api/ExecCache](../Vnpm/Api/ExecCache.lean)、[Api/ExecJob](../Vnpm/Api/ExecJob.lean)、[Runtime/ApiExecJob](../Vnpm/Runtime/ApiExecJob.lean) | [exec_command](../scripts/check_exec_command.py)、[exec_sources](../scripts/check_exec_sources.py)、[exec_tty](../scripts/check_exec_tty.py)、[api_exec](../scripts/check_api_exec.py)、[api_exec_git](../scripts/check_api_exec_git.py) |
| `libnpmfund@8.0.5` | 出资信息、合法性、遍历、按名称查询及四个库函数。 [Graph/Funding](../Vnpm/Graph/Funding.lean)、[Commands/Fund](../Vnpm/Commands/Fund.lean)、[Api/Funding](../Vnpm/Api/Funding.lean)、[Api/FundingTree](../Vnpm/Api/FundingTree.lean)、[Runtime/ApiFunding](../Vnpm/Runtime/ApiFunding.lean) | [fund](../scripts/check_fund.py)、[api_values](../scripts/check_api_values.py)、[api_funding](../scripts/check_api_funding.py)、[api_read](../scripts/check_api_read.py) |
| `libnpmorg@9.0.0` | 组织成员、角色、列表和流式库调用。 [Registry/Membership](../Vnpm/Registry/Membership.lean)、[Commands/Membership](../Vnpm/Commands/Membership.lean)、[Api/Membership](../Vnpm/Api/Membership.lean)、[Api/Transport](../Vnpm/Api/Transport.lean)、[Api/HttpReply](../Vnpm/Api/HttpReply.lean)、[Api/Stream](../Vnpm/Api/Stream.lean) | [membership](../scripts/check_membership.py)、[api_membership](../scripts/check_api_membership.py)、[api_registry](../scripts/check_api_registry.py) |
| `libnpmpack@10.0.5` | 异步打包入口、来源策略、目录与 Git 钩子、归档、缓存、远端校验与输出。 [Archive/Pack](../Vnpm/Archive/Pack.lean)、[Runtime/PackCommand](../Vnpm/Runtime/PackCommand.lean)、[Api/PackInput](../Vnpm/Api/PackInput.lean)、[Api/Pack](../Vnpm/Api/Pack.lean)、[Api/PackSteps](../Vnpm/Api/PackSteps.lean)、[Api/PackRegistry](../Vnpm/Api/PackRegistry.lean)、[Api/PackDigest](../Vnpm/Api/PackDigest.lean)、[Api/PackReceipt](../Vnpm/Api/PackReceipt.lean)、[Runtime/ApiGit](../Vnpm/Runtime/ApiGit.lean)、[Api/PackTrust](../Vnpm/Api/PackTrust.lean)、[Api/PackAttest](../Vnpm/Api/PackAttest.lean)、[Api/PackTree](../Vnpm/Api/PackTree.lean)、[Runtime/Bundles](../Vnpm/Runtime/Bundles.lean) | [pack](../scripts/check_pack.py)、[pack_cycle](../scripts/check_pack_cycle.py)、[pack_registry](../scripts/check_pack_registry.py)、[api_pack](../scripts/check_api_pack.py)、[api_pack_git](../scripts/check_api_pack_git.py)、[api_git_prepare](../scripts/check_api_git_prepare.py)、[api_git_hosted](../scripts/check_api_git_hosted.py) |
| `libnpmpublish@12.0.1` | 异步发布、暂存、来源证明和撤回。只在隔离环境中测试。 [Registry/Publish](../Vnpm/Registry/Publish.lean)、[Commands/Publish](../Vnpm/Commands/Publish.lean)、[Commands/Unpublish](../Vnpm/Commands/Unpublish.lean)、[Api/Submission](../Vnpm/Api/Submission.lean)、[Api/PublishProof](../Vnpm/Api/PublishProof.lean)、[Api/PublishBuild](../Vnpm/Api/PublishBuild.lean)、[Api/Withdraw](../Vnpm/Api/Withdraw.lean) | [publish](../scripts/check_publish.py)、[publish_cli](../scripts/check_publish_cli.py)、[unpublish](../scripts/check_unpublish.py)、[api_publish](../scripts/check_api_publish.py) |
| `libnpmsearch@10.0.0` | 查询、排序权重、筛选、库调用与逐项交付。 [Registry/Search](../Vnpm/Registry/Search.lean)、[Commands/Search](../Vnpm/Commands/Search.lean)、[Api/Search](../Vnpm/Api/Search.lean)、[Api/Stream](../Vnpm/Api/Stream.lean) | [search](../scripts/check_search.py)、[api_registry](../scripts/check_api_registry.py) |
| `libnpmteam@9.0.0` | 团队和成员列表、变更。上游 edit 本身抛出未实现错误。 [Registry/Membership](../Vnpm/Registry/Membership.lean)、[Commands/Membership](../Vnpm/Commands/Membership.lean)、[Api/Membership](../Vnpm/Api/Membership.lean)、[Api/Transport](../Vnpm/Api/Transport.lean)、[Api/HttpReply](../Vnpm/Api/HttpReply.lean)、[Api/Stream](../Vnpm/Api/Stream.lean) | [membership](../scripts/check_membership.py)、[api_membership](../scripts/check_api_membership.py)、[api_registry](../scripts/check_api_registry.py) |
| `libnpmversion@9.0.0` | 版本库入口、清单与锁文件、Git 及生命周期脚本。 [Commands/Version](../Vnpm/Commands/Version.lean)、[Api/Version](../Vnpm/Api/Version.lean)、[Api/Document](../Vnpm/Api/Document.lean)、[Api/Hook](../Vnpm/Api/Hook.lean) | [version](../scripts/check_version.py)、[api_version](../scripts/check_api_version.py)、[api_git](../scripts/check_api_git.py) |

## Arborist 模型

| 导出 | 对应行为和源码 | 差分入口 |
|---|---|---|
| `Node` | 节点与路径、有效性、捆绑关系。 [Graph/Tree](../Vnpm/Graph/Tree.lean)、[Graph/Validity](../Vnpm/Graph/Validity.lean)、[Graph/Bundle](../Vnpm/Graph/Bundle.lean)、[Api/ArbNodeRoot](../Vnpm/Api/ArbNodeRoot.lean)、[Api/ArbNodeRelations](../Vnpm/Api/ArbNodeRelations.lean)、[Api/ArbQueryPlan](../Vnpm/Api/ArbQueryPlan.lean) | [graph](../scripts/check_graph.py)、[actual](../scripts/check_actual.py)、[api_arb](../scripts/check_api_arb.py) |
| `Link` | 链接目标与路径，含继承自 Node 的成员。 [Graph/Tree](../Vnpm/Graph/Tree.lean)、[Runtime/Actual](../Vnpm/Runtime/Actual.lean)、[Api/ArbLink](../Vnpm/Api/ArbLink.lean) | [graph](../scripts/check_graph.py)、[actual](../scripts/check_actual.py)、[api_arb](../scripts/check_api_arb.py) |
| `Edge` | 边、来源、目标、满足性和问题分类。 [Graph/Tree](../Vnpm/Graph/Tree.lean)、[Graph/Dependency](../Vnpm/Graph/Dependency.lean)、[Graph/Validity](../Vnpm/Graph/Validity.lean)、[Api/ArbEdge](../Vnpm/Api/ArbEdge.lean) | [graph](../scripts/check_graph.py)、[api_arb](../scripts/check_api_arb.py) |
| `Shrinkwrap` | 锁文件读取、投影和写回。 [Lockfile/Load](../Vnpm/Lockfile/Load.lean)、[Lockfile/Rebuild](../Vnpm/Lockfile/Rebuild.lean)、[Runtime/SaveLock](../Vnpm/Runtime/SaveLock.lean)、[Api/ArbLockLoad](../Vnpm/Api/ArbLockLoad.lean)、[Api/ArbLockSave](../Vnpm/Api/ArbLockSave.lean) | [lock](../scripts/check_lock.py)、[lock_tree](../scripts/check_lock_tree.py)、[lock_save](../scripts/check_lock_save.py)、[api_arb](../scripts/check_api_arb.py) |
| `PackageExtensions` | 规则选择和包字段补充。 [Package/Extensions](../Vnpm/Package/Extensions.lean)、[Resolver/ExtensionRules](../Vnpm/Resolver/ExtensionRules.lean)、[Api/ArbIdealExtensions](../Vnpm/Api/ArbIdealExtensions.lean) | [package_extensions](../scripts/check_package_extensions.py)、[api_arb](../scripts/check_api_arb.py) |
| `NpmExtension` | 工程扩展经 Node 边界执行，仅用受控测试工程。 [Package/Transform](../Vnpm/Package/Transform.lean)、[Runtime/ExtensionModule](../Vnpm/Runtime/ExtensionModule.lean)、[Api/ArbIdealExtensions](../Vnpm/Api/ArbIdealExtensions.lean) | [module_install](../scripts/check_module_install.py)、[module_cycle](../scripts/check_module_cycle.py)、[api_arb](../scripts/check_api_arb.py) |

## 入口和成员

### @npmcli/arborist

入口 `workspaces/arborist/lib/index.js`，类型 `Class`。

- `@npmcli/arborist` 的自有成员。Class 类型含 `Arborist`、`Edge`、`Link`、`Node`、`NpmExtension`、`PackageExtensions`、`Shrinkwrap`。
- `@npmcli/arborist` 的原型。AsyncFunction 类型含 `audit`、`buildIdealTree`、`createIsolatedTree`、`dedupe`、`loadActual`、`loadVirtual`、`lockfileString`、`makeIdealGraph`、`prune`、`rebuild`、`reify`。Function 类型含 `addTracker`、`excludeWorkspacesDependencySet`、`finishTracker`、`workspaceDependencySet`、`workspaceNodes`。get 类型含 `explicitRequests`。
- `Edge` 的自有成员。object 类型含 `errors`、`types`。
- `Edge` 的原型。Function 类型含 `detach`、`explain`、`reload`、`satisfiedBy`、`toJSON`。get 类型含 `accept`、`bundled`、`dev`、`error`、`from`、`invalid`、`missing`、`name`、`optional`、`peer`、`peerLocal`、`prod`、`rawSpec`、`spec`、`to`、`type`、`valid`、`workspace`。
- `Link` 的原型。Function 类型含 `addEdgeIn`、`addEdgeOut`、`assertRootOverrides`、`canDedupe`、`canReplace`、`canReplaceWith`、`deleteEdgeIn`、`explain`、`getBundler`、`inNodeModules`、`isDescendantOf`、`matches`、`querySelectorAll`、`recalculateOutEdgesOverrides`、`replace`、`replaceWith`、`resetDepFlags`、`resolve`、`satisfies`、`shouldOmit`、`toJSON`、`unsetDepFlags`、`updateOverridesEdgeInAdded`、`updateOverridesEdgeInRemoved`。GeneratorFunction 类型含 `ancestry`。get 类型含 `binPaths`、`depth`、`fsTop`、`global`、`globalTop`、`hasInstallScript`、`inBundle`、`inDepBundle`、`isFsTop`、`isLink`、`isProjectRoot`、`isRegistryDependency`、`isRoot`、`isTop`、`isWorkspace`、`overridden`、`packageName`、`pkgid`、`resolveParent`、`top`、`version`。get/set 类型含 `children`、`fsParent`、`meta`、`package`、`parent`、`resolved`、`root`、`target`、`workspaces`。
- `Node` 的原型。Function 类型含 `addEdgeIn`、`addEdgeOut`、`assertRootOverrides`、`canDedupe`、`canReplace`、`canReplaceWith`、`deleteEdgeIn`、`explain`、`getBundler`、`inNodeModules`、`isDescendantOf`、`matches`、`querySelectorAll`、`recalculateOutEdgesOverrides`、`replace`、`replaceWith`、`resetDepFlags`、`resolve`、`satisfies`、`shouldOmit`、`toJSON`、`unsetDepFlags`、`updateOverridesEdgeInAdded`、`updateOverridesEdgeInRemoved`。GeneratorFunction 类型含 `ancestry`。get 类型含 `binPaths`、`depth`、`fsTop`、`global`、`globalTop`、`hasInstallScript`、`inBundle`、`inDepBundle`、`isFsTop`、`isLink`、`isProjectRoot`、`isRegistryDependency`、`isRoot`、`isTop`、`isWorkspace`、`overridden`、`packageName`、`pkgid`、`resolveParent`、`top`、`version`。get/set 类型含 `fsParent`、`meta`、`package`、`parent`、`root`、`target`、`workspaces`。
- `NpmExtension` 的自有成员。Class 类型含 `NpmExtension`。Function 类型含 `discover`、`hasExtensionFile`、`hashFile`。string 类型含 `EXTENSION_POINT`。
- `NpmExtension` 的原型。AsyncFunction 类型含 `load`。Function 类型含 `apply`。
- `PackageExtensions` 的自有成员。Class 类型含 `PackageExtensions`。Function 类型含 `canonicalHash`、`canonicalStringify`、`parseSelector`、`rangeMatches`。object 类型含 `EXTENSION_FIELDS`。
- `PackageExtensions` 的原型。Function 类型含 `apply`、`match`、`wouldMatch`。
- `Shrinkwrap` 的自有成员。AsyncFunction 类型含 `reset`。Function 类型含 `load`、`metaFromNode`。get 类型含 `defaultLockfileVersion`、`keyOrder`。
- `Shrinkwrap` 的原型。AsyncFunction 类型含 `load`。Function 类型含 `add`、`addEdge`、`checkYarnLock`、`commit`、`delete`、`get`、`inferFormattingOptions`、`reset`、`save`、`toJSON`、`toString`。get 类型含 `loadFiles`、`resetFiles`。

### @npmcli/config

入口 `workspaces/config/lib/index.js`，类型 `Class`。

- `@npmcli/config` 的自有成员。Function 类型含 `getTypesFromDefinitions`。get 类型含 `typeDefs`。
- `@npmcli/config` 的原型。AsyncFunction 类型含 `load`、`loadLocalPrefix`、`loadProjectConfig`、`save`。Function 类型含 `abbrevHandler`、`checkUnknown`、`clearCredentialsByURI`、`delete`、`find`、`get`、`getCredentialsByURI`、`getUnknownConfigs`、`getUnknownPositionals`、`invalidHandler`、`isDefault`、`loadBuiltinConfig`、`loadCLI`、`loadDefaults`、`loadEnv`、`loadGlobalConfig`、`loadGlobalPrefix`、`loadHome`、`loadUserConfig`、`logWarnings`、`parseField`、`queueWarning`、`removeUnknownPositional`、`removeWarning`、`repair`、`set`、`setCredentialsByURI`、`setEnvs`、`unknownHandler`、`validate`。get 类型含 `flat`、`list`、`loaded`、`prefix`、`valid`。

### libnpmaccess

入口 `workspaces/libnpmaccess/lib/index.js`，类型 `object`。

- `libnpmaccess` 的自有成员。AsyncFunction 类型含 `getCollaborators`、`getPackages`、`getVisibility`、`removePermissions`、`setAccess`、`setMfa`、`setPermissions`。

### libnpmdiff

入口 `workspaces/libnpmdiff/lib/index.js`，类型 `AsyncFunction`。

### libnpmexec

入口 `workspaces/libnpmexec/lib/index.js`，类型 `AsyncFunction`。

### libnpmfund

入口 `workspaces/libnpmfund/lib/index.js`，类型 `object`。

- `libnpmfund` 的自有成员。AsyncFunction 类型含 `read`。Function 类型含 `isValidFunding`、`normalizeFunding`、`readTree`。

### libnpmorg

入口 `workspaces/libnpmorg/lib/index.js`，类型 `object`。

- `libnpmorg` 的自有成员。Function 类型含 `ls`、`rm`、`set`。
- `ls` 的自有成员。Function 类型含 `stream`。

### libnpmpack

入口 `workspaces/libnpmpack/lib/index.js`，类型 `AsyncFunction`。

调用 `pack(dir, { tree })` 时，[Lean](../Vnpm/Api/PackTree.lean) 选择打包字段，指定项目根的 `bundleDependencies` 和各依赖的普通及可选边，给出短路读取的顺序。[适配器](../workspaces/pack-tree.cjs)在调用方对象上访问 Map、getter 和链接目标，以对象身份识别循环。传入的树决定文件选择，归档内容和权限仍按实际项目读取。[捆绑目录](../Vnpm/Runtime/Bundles.lean)须在打包目录内，边对应的安装位置与磁盘真实路径必须一致。此接口假定打包期间依赖树和文件系统保持稳定。任意代理、会改变树的 getter 和并发改名尚未验证。

[差分](../scripts/js/pack-tree.cjs)使用两种 Arborist 加载的树，另有内存清单、工作区、循环、链接及拒绝用例。[证明](../Vnpm/Proofs/ApiPackTree.lean)涵盖边的读取与选择、协议编码和目录校验。JS 对象身份、文件读取及真实路径解析属于运行时边界。

### libnpmpublish

入口 `workspaces/libnpmpublish/lib/index.js`，类型 `object`。

- `libnpmpublish` 的自有成员。AsyncFunction 类型含 `publish`、`unpublish`。

### libnpmsearch

入口 `workspaces/libnpmsearch/lib/index.js`，类型 `Function`。

- `libnpmsearch` 的自有成员。Function 类型含 `stream`。

### libnpmteam

入口 `workspaces/libnpmteam/lib/index.js`，类型 `object`。

- `libnpmteam` 的自有成员。AsyncFunction 类型含 `destroy`、`rm`。Function 类型含 `add`、`create`、`edit`、`lsTeams`、`lsUsers`。
- `lsTeams` 的自有成员。Function 类型含 `stream`。
- `lsUsers` 的自有成员。Function 类型含 `stream`。

### libnpmversion

入口 `workspaces/libnpmversion/lib/index.js`，类型 `AsyncFunction`。
