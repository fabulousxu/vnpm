# 命令与选项覆盖表

固定上游 `7acc37758c66bd6c7fb04d80e21b61c2e886a71a`。运行 `python3 scripts/check_matrix.py --write` 通过校验后生成本表。默认差分只读本表，发现过期时失败。

- 68 个顶层命令、11 个子命令、56 个别名。77 个可执行路径共用 50 个[处理分支](../Vnpm/CLI/Handler.lean)。
- 191 个全局配置键，139 个帮助选项定义，555 处命令选项引用。各命令仅列帮助声明的长选项，顺序与上游一致。同名局部选项按所在子命令区分。
- 在一次性导出与相同临时项目上运行 135 组命令，包括两个父命令的无效子命令。别名使用相同参数。分别核对退出码、输出、文件和本地请求。凭据、浏览器及注册表均为测试替身。
- 原测列相对于 `test/lib/commands/`，共 77 个文件。套件列给出一个默认差分入口。映射只说明文件与命令的关系，各文件的原始测试在独立导出中另跑。
- 工作区列按上游元数据标注，显式表示忽略隐式选择。[分派定理](../Vnpm/Proofs/Dispatch.lean)覆盖目录、帮助引用和实际运行分支的存在性。每行仅给出一个代表场景，未穷举全部参数组合或证明完整的行为等价。

## 分派与回归入口

| 路径 | 别名 | 分支 | 工作区 | 退出码 | 原测 | 套件 |
| --- | --- | --- | --- | ---: | --- | --- |
| `access` | — | `access` | — | 0 | `access.js` | [access](../scripts/check_access.py) |
| `approve-scripts` | — | `installScripts` | — | 0 | `approve-scripts.js` | [script_commands](../scripts/check_script_commands.py) |
| `audit` | — | `audit` | 支持 | 0 | `audit.js` | [audit_cli](../scripts/check_audit_cli.py) |
| `bugs` | `issues` | `bugs` | 支持 | 0 | `bugs.js` | [package_url](../scripts/check_package_url.py) |
| `cache` | — | `cache` | — | 0 | `cache.js` | [cache_cli](../scripts/check_cache_cli.py) |
| `ci` | `clean-install` `ic` `install-clean` `isntall-clean` | `install` | 支持 | 0 | `ci.js` | [ci](../scripts/check_ci.py) |
| `completion` | — | `completion` | — | 0 | `completion.js` | [completion](../scripts/check_completion.py) |
| `config` | `c` | `config` | — | 0 | `config.js` | [config](../scripts/check_config.py) |
| `dedupe` | `ddp` | `install` | 支持 | 0 | `dedupe.js` | [reify](../scripts/check_reify.py) |
| `deny-scripts` | — | `installScripts` | — | 0 | `deny-scripts.js` | [script_commands](../scripts/check_script_commands.py) |
| `deprecate` | — | `deprecate` | — | 0 | `deprecate.js` | [deprecate](../scripts/check_deprecate.py) |
| `diff` | — | `diff` | 支持 | 0 | `diff.js` | [diff_cli](../scripts/check_diff_cli.py) |
| `dist-tag` | `dist-tags` | `distTag` | 支持 | 0 | `dist-tag.js` | [dist_tag](../scripts/check_dist_tag.py) |
| `docs` | `home` | `docs` | 支持 | 0 | `docs.js` | [package_url](../scripts/check_package_url.py) |
| `doctor` | — | `doctor` | — | 0 | `doctor.js` | [doctor](../scripts/check_doctor.py) |
| `edit` | — | `edit` | — | 254 | `edit.js` | [browse](../scripts/check_browse.py) |
| `exec` | `x` | `exec` | 支持 | 0 | `exec.js` | [exec](../scripts/check_exec.py) |
| `explain` | `why` | `explain` | 支持 | 1 | `explain.js` | [explain](../scripts/check_explain.py) |
| `explore` | — | `explore` | — | 254 | `explore.js` | [browse](../scripts/check_browse.py) |
| `find-dupes` | — | `install` | 支持 | 0 | `find-dupes.js` | [reify](../scripts/check_reify.py) |
| `fund` | — | `fund` | 支持 | 0 | `fund.js` | [fund](../scripts/check_fund.py) |
| `get` | — | `config` | — | 0 | `get.js` | [config](../scripts/check_config.py) |
| `help` | `hlep` | `help` | — | 0 | `help.js` | [help](../scripts/check_help.py) |
| `help-search` | — | `helpSearch` | — | 0 | `help-search.js` | [help](../scripts/check_help.py) |
| `init` | `create` `innit` | `init` | 支持 | 0 | `init.js` | [init](../scripts/check_init.py) |
| `install` | `add` `i` `in` `ins` `inst` `insta` `instal` `isnt` `isnta` `isntal` `isntall` | `install` | 支持 | 0 | `install.js` | [install_cli](../scripts/check_install_cli.py) |
| `install-ci-test` | `cit` `clean-install-test` `sit` | `installTest` | 支持 | 0 | `install-ci-test.js` | [root_lifecycle](../scripts/check_root_lifecycle.py) |
| `install-scripts` | — | `installScripts` | — | 0 | `install-scripts.js` | [script_commands](../scripts/check_script_commands.py) |
| `install-test` | `it` | `installTest` | 支持 | 0 | `install-test.js` | [root_lifecycle](../scripts/check_root_lifecycle.py) |
| `link` | `ln` | `link` | 支持 | 0 | `link.js` | [link](../scripts/check_link.py) |
| `ll` | `la` | `listing` | 支持 | 0 | `ll.js` | [ls](../scripts/check_ls.py) |
| `login` | — | `login` | — | 0 | `login.js` | [login](../scripts/check_login.py) |
| `logout` | — | `logout` | — | 0 | `logout.js` | [logout](../scripts/check_logout.py) |
| `ls` | `list` | `listing` | 支持 | 0 | `ls.js` | [ls](../scripts/check_ls.py) |
| `org` | `ogr` | `membership` | — | 0 | `org.js` | [membership](../scripts/check_membership.py) |
| `outdated` | — | `outdated` | 支持 | 0 | `outdated.js` | [outdated](../scripts/check_outdated.py) |
| `owner` | `author` | `owner` | 支持 | 0 | `owner.js` | [owner](../scripts/check_owner.py) |
| `pack` | — | `pack` | 支持 | 0 | `pack.js` | [pack](../scripts/check_pack.py) |
| `patch` | — | `patch` | — | 0 | `patch.js` | [patch_catalog](../scripts/check_patch_catalog.py) |
| `ping` | — | `ping` | — | 1 | `ping.js` | [ping](../scripts/check_ping.py) |
| `pkg` | — | `pkg` | 支持 | 0 | `pkg.js` | [pkg](../scripts/check_pkg.py) |
| `prefix` | — | `prefixPath` | — | 0 | `prefix.js` | [cli](../scripts/check_cli.py) |
| `profile` | — | `profile` | — | 0 | `profile.js` | [profile](../scripts/check_profile.py) |
| `prune` | — | `install` | 支持 | 0 | `prune.js` | [reify](../scripts/check_reify.py) |
| `publish` | — | `publish` | 支持 | 0 | `publish.js` | [publish_cli](../scripts/check_publish_cli.py) |
| `query` | — | `query` | 支持 | 0 | `query.js` | [query_cli](../scripts/check_query_cli.py) |
| `rebuild` | `rb` | `rebuild` | 支持 | 0 | `rebuild.js` | [rebuild](../scripts/check_rebuild.py) |
| `repo` | — | `repo` | 支持 | 0 | `repo.js` | [package_url](../scripts/check_package_url.py) |
| `restart` | — | `script` | 支持 | 0 | `restart.js` | [run](../scripts/check_run.py) |
| `root` | — | `root` | — | 0 | `root.js` | [cli](../scripts/check_cli.py) |
| `run` | `run-script` `rum` `urn` | `script` | 支持 | 0 | `run.js` | [run](../scripts/check_run.py) |
| `sbom` | — | `sbom` | 显式 | 0 | `sbom.js` | [sbom](../scripts/check_sbom.py) |
| `search` | `find` `s` `se` | `searchRegistry` | — | 0 | `search.js` | [search](../scripts/check_search.py) |
| `set` | — | `config` | — | 0 | `set.js` | [config](../scripts/check_config.py) |
| `stage` | — | 选择子命令 | — | 1 | `stage/index.js` | [stage](../scripts/check_stage.py) |
| `stage publish` | — | `publish` | 支持 | 0 | `stage/index.js` | [publish_cli](../scripts/check_publish_cli.py) |
| `stage list` | — | `stage` | — | 0 | `stage/list.js` | [stage](../scripts/check_stage.py) |
| `stage view` | — | `stage` | — | 0 | `stage/view.js` | [stage](../scripts/check_stage.py) |
| `stage approve` | — | `stage` | — | 0 | `stage/approve.js` | [stage](../scripts/check_stage.py) |
| `stage reject` | — | `stage` | — | 0 | `stage/reject.js` | [stage](../scripts/check_stage.py) |
| `stage download` | — | `stage` | — | 0 | `stage/download.js` | [stage_download](../scripts/check_stage_download.py) |
| `start` | — | `script` | 支持 | 0 | `start.js` | [run](../scripts/check_run.py) |
| `stop` | — | `script` | 支持 | 0 | `stop.js` | [run](../scripts/check_run.py) |
| `team` | — | `membership` | — | 0 | `team.js` | [membership](../scripts/check_membership.py) |
| `test` | `tst` `t` | `script` | 支持 | 0 | `test.js` | [run](../scripts/check_run.py) |
| `token` | — | `token` | — | 0 | `token.js` | [token](../scripts/check_token.py) |
| `trust` | — | 选择子命令 | — | 1 | 见子命令 | [trust](../scripts/check_trust.py) |
| `trust github` | — | `trust` | — | 0 | `trust/github.js` | [trust](../scripts/check_trust.py) |
| `trust gitlab` | — | `trust` | — | 0 | `trust/gitlab.js` | [trust](../scripts/check_trust.py) |
| `trust circleci` | — | `trust` | — | 0 | `trust/circleci.js` | [trust](../scripts/check_trust.py) |
| `trust list` | — | `trust` | — | 0 | `trust/list.js` | [trust](../scripts/check_trust.py) |
| `trust revoke` | — | `trust` | — | 0 | `trust/revoke.js` | [trust](../scripts/check_trust.py) |
| `undeprecate` | — | `deprecate` | — | 0 | `undeprecate.js` | [deprecate](../scripts/check_deprecate.py) |
| `uninstall` | `unlink` `remove` `rm` `r` `un` | `install` | 支持 | 0 | `uninstall.js` | [reify](../scripts/check_reify.py) |
| `unpublish` | — | `unpublish` | 支持 | 0 | `unpublish.js` | [unpublish](../scripts/check_unpublish.py) |
| `update` | `u` `up` `upgrade` `udpate` | `install` | 支持 | 0 | `update.js` | [reify](../scripts/check_reify.py) |
| `version` | `verison` | `version` | 支持 | 0 | `version.js` | [version](../scripts/check_version.py) |
| `view` | `info` `show` `v` | `view` | 支持 | 0 | `view.js` | [view](../scripts/check_view.py) |
| `whoami` | — | `whoami` | — | 0 | `whoami.js` | [whoami](../scripts/check_whoami.py) |

## 帮助中声明的选项

按声明路径另执行 555 对命令，逐项比较退出码、两个输出流、文件和本地请求。其中 478 对成功，77 对非零退出。每个选项独立使用该命令的临时示例项目。非零列列出两边退出码一致的选项，其余退出码均为 0。空白项目没有工作区，指定缺失工作区会覆盖错误路径。成功退出不能说明所有选项组合都生效。

参数取值和项目见 [option_examples](../scripts/check_matrix.py)，另由 [check_options](../scripts/check_options.py) 验证解析后的值、警告与原始单词。

| 路径 | 选项 | 非零退出 |
| --- | --- | --- |
| `access` | `--json` `--otp` `--registry` | — |
| `approve-scripts` | `--all` `--allow-scripts-pending` `--allow-scripts-pin` `--json` | `--allow-scripts-pending` → 1 |
| `audit` | `--audit-level` `--dry-run` `--force` `--json` `--package-lock-only` `--package-lock` `--omit` `--include` `--foreground-scripts` `--ignore-scripts` `--include-attestations` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` | `--workspace` → 1 `--workspaces` → 1 |
| `bugs` | `--browser` `--registry` `--workspace` `--workspaces` `--include-workspace-root` | — |
| `cache` | `--cache` | — |
| `ci` | `--install-strategy` `--legacy-bundling` `--global-style` `--omit` `--include` `--strict-peer-deps` `--foreground-scripts` `--ignore-scripts` `--allow-directory` `--allow-file` `--allow-git` `--allow-remote` `--allow-scripts` `--strict-allow-scripts` `--dangerously-allow-all-scripts` `--audit` `--bin-links` `--fund` `--dry-run` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` | `--allow-scripts` → 1 `--workspace` → 1 `--workspaces` → 1 |
| `completion` | — | — |
| `config` | `--json` `--global` `--editor` `--location` `--long` | — |
| `dedupe` | `--install-strategy` `--legacy-bundling` `--global-style` `--strict-peer-deps` `--package-lock` `--omit` `--include` `--ignore-scripts` `--allow-directory` `--allow-file` `--allow-git` `--allow-remote` `--audit` `--bin-links` `--fund` `--dry-run` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` | `--workspace` → 1 `--workspaces` → 1 |
| `deny-scripts` | `--all` `--allow-scripts-pending` `--allow-scripts-pin` `--json` | `--allow-scripts-pending` → 1 |
| `deprecate` | `--registry` `--otp` `--dry-run` | — |
| `diff` | `--diff` `--diff-name-only` `--diff-unified` `--diff-ignore-all-space` `--diff-no-prefix` `--diff-src-prefix` `--diff-dst-prefix` `--diff-text` `--global` `--tag` `--workspace` `--workspaces` `--include-workspace-root` | `--global` → 254 `--workspace` → 1 `--workspaces` → 1 |
| `dist-tag` | `--workspace` `--workspaces` `--include-workspace-root` | — |
| `docs` | `--browser` `--registry` `--workspace` `--workspaces` `--include-workspace-root` | — |
| `doctor` | `--registry` | — |
| `edit` | `--editor` | `--editor` → 254 |
| `exec` | `--package` `--call` `--workspace` `--workspaces` `--include-workspace-root` `--allow-scripts` `--strict-allow-scripts` `--dangerously-allow-all-scripts` | `--workspace` → 1 `--workspaces` → 1 |
| `explain` | `--json` `--workspace` | `--json` → 1 `--workspace` → 1 |
| `explore` | `--shell` | `--shell` → 254 |
| `find-dupes` | `--install-strategy` `--legacy-bundling` `--global-style` `--strict-peer-deps` `--package-lock` `--omit` `--include` `--ignore-scripts` `--audit` `--bin-links` `--fund` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` | `--workspace` → 1 `--workspaces` → 1 |
| `fund` | `--json` `--browser` `--unicode` `--workspace` `--which` | `--workspace` → 1 |
| `get` | `--long` | — |
| `help` | `--viewer` | — |
| `help-search` | `--long` | — |
| `init` | `--init-author-name` `--init-author-url` `--init-license` `--init-module` `--init-type` `--init-version` `--init-private` `--yes` `--force` `--scope` `--workspace` `--workspaces` `--workspaces-update` `--include-workspace-root` | — |
| `install` | `--save` `--save-exact` `--global` `--install-strategy` `--legacy-bundling` `--global-style` `--omit` `--include` `--strict-peer-deps` `--prefer-dedupe` `--package-lock` `--package-lock-only` `--foreground-scripts` `--ignore-scripts` `--allow-directory` `--allow-file` `--allow-git` `--allow-remote` `--allow-scripts` `--strict-allow-scripts` `--dangerously-allow-all-scripts` `--audit` `--before` `--min-release-age` `--min-release-age-exclude` `--bin-links` `--fund` `--dry-run` `--cpu` `--os` `--libc` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` | `--allow-scripts` → 1 `--workspace` → 1 `--workspaces` → 1 |
| `install-ci-test` | `--install-strategy` `--legacy-bundling` `--global-style` `--omit` `--include` `--strict-peer-deps` `--foreground-scripts` `--ignore-scripts` `--allow-directory` `--allow-file` `--allow-git` `--allow-remote` `--allow-scripts` `--strict-allow-scripts` `--dangerously-allow-all-scripts` `--audit` `--bin-links` `--fund` `--dry-run` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` | `--allow-scripts` → 1 `--workspace` → 1 `--workspaces` → 1 |
| `install-scripts` | `--all` `--allow-scripts-pin` `--dry-run` `--json` | `--all` → 1 |
| `install-test` | `--save` `--save-exact` `--global` `--install-strategy` `--legacy-bundling` `--global-style` `--omit` `--include` `--strict-peer-deps` `--prefer-dedupe` `--package-lock` `--package-lock-only` `--foreground-scripts` `--ignore-scripts` `--allow-directory` `--allow-file` `--allow-git` `--allow-remote` `--allow-scripts` `--strict-allow-scripts` `--dangerously-allow-all-scripts` `--audit` `--before` `--min-release-age` `--min-release-age-exclude` `--bin-links` `--fund` `--dry-run` `--cpu` `--os` `--libc` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` | `--allow-scripts` → 1 `--workspace` → 1 `--workspaces` → 1 |
| `link` | `--save` `--save-exact` `--global` `--install-strategy` `--legacy-bundling` `--global-style` `--strict-peer-deps` `--package-lock` `--omit` `--include` `--ignore-scripts` `--allow-directory` `--allow-file` `--allow-git` `--allow-remote` `--audit` `--bin-links` `--fund` `--dry-run` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` | `--global` → 1 `--dry-run` → 254 `--workspace` → 1 `--workspaces` → 1 |
| `ll` | `--all` `--json` `--long` `--parseable` `--global` `--depth` `--omit` `--include` `--link` `--package-lock-only` `--unicode` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` | `--global` → 254 `--workspace` → 1 `--workspaces` → 1 |
| `login` | `--registry` `--scope` `--auth-type` | — |
| `logout` | `--registry` `--scope` | — |
| `ls` | `--all` `--json` `--long` `--parseable` `--global` `--depth` `--omit` `--include` `--link` `--package-lock-only` `--unicode` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` | `--global` → 254 `--workspace` → 1 `--workspaces` → 1 |
| `org` | `--registry` `--otp` `--json` `--parseable` | — |
| `outdated` | `--all` `--json` `--long` `--parseable` `--global` `--workspace` `--before` `--min-release-age` `--min-release-age-exclude` | `--global` → 254 `--workspace` → 1 |
| `owner` | `--registry` `--otp` `--workspace` `--workspaces` | `--workspace` → 1 `--workspaces` → 1 |
| `pack` | `--dry-run` `--json` `--pack-destination` `--workspace` `--workspaces` `--include-workspace-root` `--ignore-scripts` | `--workspace` → 1 `--workspaces` → 1 |
| `patch` | `--patches-dir` `--allow-unused-patches` `--ignore-patch-failures` `--edit-dir` `--ignore-existing` `--keep-edit-dir` `--to` `--registry` | — |
| `ping` | `--registry` | `--registry` → 1 |
| `pkg` | `--force` `--json` `--workspace` `--workspaces` | `--workspace` → 1 `--workspaces` → 1 |
| `prefix` | `--global` | — |
| `profile` | `--registry` `--json` `--parseable` `--otp` | — |
| `prune` | `--omit` `--include` `--dry-run` `--json` `--foreground-scripts` `--ignore-scripts` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` | `--workspace` → 1 `--workspaces` → 1 |
| `publish` | `--tag` `--access` `--dry-run` `--otp` `--workspace` `--workspaces` `--include-workspace-root` `--provenance` | `--workspace` → 1 `--workspaces` → 1 |
| `query` | `--global` `--workspace` `--workspaces` `--include-workspace-root` `--package-lock-only` `--expect-results` `--before` `--min-release-age` `--min-release-age-exclude` | `--global` → 254 `--workspace` → 1 `--workspaces` → 1 |
| `rebuild` | `--global` `--bin-links` `--foreground-scripts` `--ignore-scripts` `--allow-scripts` `--strict-allow-scripts` `--dangerously-allow-all-scripts` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` | `--global` → 254 `--allow-scripts` → 1 `--workspace` → 1 `--workspaces` → 1 |
| `repo` | `--browser` `--registry` `--workspace` `--workspaces` `--include-workspace-root` | — |
| `restart` | `--ignore-scripts` `--script-shell` | — |
| `root` | `--global` | — |
| `run` | `--workspace` `--workspaces` `--include-workspace-root` `--if-present` `--ignore-scripts` `--foreground-scripts` `--script-shell` | `--workspace` → 1 `--workspaces` → 1 |
| `sbom` | `--omit` `--package-lock-only` `--sbom-format` `--sbom-type` `--workspace` `--workspaces` | `--workspace` → 1 `--workspaces` → 1 |
| `search` | `--json` `--color` `--parseable` `--description` `--searchlimit` `--searchopts` `--searchexclude` `--registry` `--prefer-online` `--prefer-offline` `--offline` | `--offline` → 1 |
| `set` | `--global` `--location` | — |
| `stage` | — | — |
| `stage publish` | `--tag` `--access` `--dry-run` `--otp` `--workspace` `--workspaces` `--include-workspace-root` `--provenance` | `--workspace` → 1 `--workspaces` → 1 |
| `stage list` | `--json` `--registry` | — |
| `stage view` | `--json` `--registry` | — |
| `stage approve` | `--otp` `--registry` | — |
| `stage reject` | `--otp` `--registry` | — |
| `stage download` | `--json` `--registry` | — |
| `start` | `--ignore-scripts` `--script-shell` | — |
| `stop` | `--ignore-scripts` `--script-shell` | — |
| `team` | `--registry` `--otp` `--parseable` `--json` | — |
| `test` | `--ignore-scripts` `--script-shell` | — |
| `token` | `--name` `--token-description` `--expires` `--packages` `--packages-all` `--scopes` `--orgs` `--packages-and-scopes-permission` `--orgs-permission` `--cidr` `--bypass-2fa` `--password` `--registry` `--otp` `--read-only` | — |
| `trust` | — | — |
| `trust github` | `--file` `--repository` `--environment` `--allow-publish` `--allow-stage-publish` `--dry-run` `--json` `--registry` `--yes` | — |
| `trust gitlab` | `--file` `--project` `--environment` `--allow-publish` `--allow-stage-publish` `--dry-run` `--json` `--registry` `--yes` | — |
| `trust circleci` | `--org-id` `--project-id` `--pipeline-definition-id` `--vcs-origin` `--context-id` `--allow-publish` `--allow-stage-publish` `--dry-run` `--json` `--registry` `--yes` | — |
| `trust list` | `--json` `--registry` | — |
| `trust revoke` | `--id` `--dry-run` `--registry` | — |
| `undeprecate` | `--registry` `--otp` `--dry-run` | — |
| `uninstall` | `--save` `--global` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` | `--workspace` → 1 `--workspaces` → 1 |
| `unpublish` | `--dry-run` `--force` `--workspace` `--workspaces` | `--workspace` → 1 `--workspaces` → 1 |
| `update` | `--save` `--global` `--install-strategy` `--legacy-bundling` `--global-style` `--omit` `--include` `--strict-peer-deps` `--package-lock` `--foreground-scripts` `--ignore-scripts` `--allow-scripts` `--strict-allow-scripts` `--dangerously-allow-all-scripts` `--audit` `--before` `--min-release-age` `--min-release-age-exclude` `--bin-links` `--fund` `--dry-run` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` | `--allow-scripts` → 1 `--workspace` → 1 `--workspaces` → 1 |
| `version` | `--allow-same-version` `--commit-hooks` `--git-tag-version` `--json` `--preid` `--sign-git-tag` `--save` `--workspace` `--workspaces` `--workspaces-update` `--include-workspace-root` `--ignore-scripts` | `--workspace` → 1 `--workspaces` → 1 |
| `view` | `--json` `--workspace` `--workspaces` `--include-workspace-root` | — |
| `whoami` | `--registry` | — |

## 已链接的工作区

用具备两个已安装子包和 v3 锁文件的项目重跑 95 对工作区选项。单选指定 fixture-a，多选启用全部工作区，包含根包时显式启用多选。下表给出实际退出码，破折号表示命令没有声明该选项。另对非零项补齐目标后重跑 4 对，均成功。diff 的相对路径从每个子包解析，explain 需要已安装的查询对象。

| 路径 | `--workspace` | `--workspaces` | `--include-workspace-root` |
| --- | ---: | ---: | ---: |
| `audit` | 0 | 0 | 0 |
| `bugs` | 0 | 0 | 0 |
| `ci` | 0 | 0 | 0 |
| `dedupe` | 0 | 0 | 0 |
| `diff` | 254 | 254 | 254 |
| `dist-tag` | 0 | 0 | 0 |
| `docs` | 0 | 0 | 0 |
| `exec` | 0 | 0 | 0 |
| `explain` | 1 | — | — |
| `find-dupes` | 0 | 0 | 0 |
| `fund` | 0 | — | — |
| `init` | 0 | 0 | 0 |
| `install` | 0 | 0 | 0 |
| `install-ci-test` | 0 | 0 | 0 |
| `install-test` | 0 | 0 | 0 |
| `link` | 0 | 0 | 0 |
| `ll` | 0 | 0 | 0 |
| `ls` | 0 | 0 | 0 |
| `outdated` | 0 | — | — |
| `owner` | 0 | 0 | — |
| `pack` | 0 | 0 | 0 |
| `pkg` | 0 | 0 | — |
| `prune` | 0 | 0 | 0 |
| `publish` | 0 | 0 | 0 |
| `query` | 0 | 0 | 0 |
| `rebuild` | 0 | 0 | 0 |
| `repo` | 0 | 0 | 0 |
| `run` | 0 | 0 | 0 |
| `sbom` | 0 | 0 | — |
| `stage publish` | 0 | 0 | 0 |
| `uninstall` | 0 | 0 | 0 |
| `unpublish` | 0 | 0 | — |
| `update` | 0 | 0 | 0 |
| `version` | 0 | 0 | 0 |
| `view` | 0 | 0 | 0 |

## 其他非零选项的追加场景

保留前表的原输入和错误，再执行以下 22 对命令。按场景补齐本地依赖和全局目录、使用受控的编辑器和 shell、改用允许的子命令或切换参数。link 的 global 改为 false，search 的 offline 改为 false。另测 npm 与 vnpm 互写缓存后加 offline=true 检索，检查内容、请求数和缓存不变。ping 使用成功的回环响应，分别核对两个流的毫秒数并留存原文。

deny-scripts 不支持单独列举待审条目。ci 和 install-ci-test 在项目模式下拒绝命令行脚本许可，全局模式下拒绝 ci 本身。这三项在追加场景中仍非零。

| 命令 | 选项 | 初次退出 | 追加退出 |
| --- | --- | ---: | ---: |
| `approve-scripts` | `--allow-scripts-pending` | 1 | 0 |
| `ci` | `--allow-scripts` | 1 | 1 |
| `deny-scripts` | `--allow-scripts-pending` | 1 | 1 |
| `diff` | `--global` | 254 | 0 |
| `edit` | `--editor` | 254 | 0 |
| `explain` | `--json` | 1 | 0 |
| `explore` | `--shell` | 254 | 0 |
| `install` | `--allow-scripts` | 1 | 0 |
| `install-ci-test` | `--allow-scripts` | 1 | 1 |
| `install-scripts` | `--all` | 1 | 0 |
| `install-test` | `--allow-scripts` | 1 | 0 |
| `link` | `--global` | 1 | 0 |
| `link` | `--dry-run` | 254 | 0 |
| `ll` | `--global` | 254 | 0 |
| `ls` | `--global` | 254 | 0 |
| `outdated` | `--global` | 254 | 0 |
| `ping` | `--registry` | 1 | 0 |
| `query` | `--global` | 254 | 0 |
| `rebuild` | `--global` | 254 | 0 |
| `rebuild` | `--allow-scripts` | 1 | 0 |
| `search` | `--offline` | 1 | 0 |
| `update` | `--allow-scripts` | 1 | 0 |

## 工作区分派与错误顺序

[离线差分](../scripts/check_command_coverage.py)另执行 231 对命令，逐字节比较两个输出流，核对退出状态和文件树。受控脚本只在选中的子包写一次事件名，其余场景的文件树须与初始状态相同。四个生命周期命令支持工作区选择，但帮助未声明 `--workspace`，故在此单列。

原测名按固定提交的 `test/lib/` 源码核对，仅作场景索引。表中计数是新增 CLI 对照，不计作执行上游 TAP。隐式选择只覆盖所列分支。

| 上游文件 | 原测名 | 对数 | 检查范围 |
| --- | --- | ---: | --- |
| `npm.js` | `workspaces in global mode` | 133 | 全部可执行路径及别名，`--global --workspaces` 先报全局模式错误 |
| `npm.js` | `explicit workspace rejection` | 44 | 不支持工作区的路径及别名，显式选择子包时报 `ENOWORKSPACES` |
| `npm.js` | `implicit workspace rejection` | 12 | 子包内隐式选择被拒绝的 11 个拼写，另测 `team` 在子包内显式选择 |
| `commands/config.js` | `config ignores workspaces` | 1 | `config --workspaces` 报 `ENOWORKSPACES` |
| `npm.js` | `implicit workspace accept` | 1 | 子包内 `org` 忽略隐式选择，缺少操作时报 `EUSAGE` |
| `npm.js` | `--no-workspaces with --workspace` | 3 | `run`、`stage`、`trust` 参数冲突，后两者同时请求帮助 |
| `npm.js` | `no subcommand provided` | 2 | 全局模式与工作区并用时，父命令缺少子命令先报用法错误 |
| `npm.js` | `unknown subcommand` | 2 | 同样组合下，父命令先报告未知子命令 |
| `npm.js` | `subcommand help with --usage` | 13 | 同样组合下，两个父命令和 11 个子命令优先显示帮助 |
| `npm.js` | `command with workspaces support` | 8 | `run test` 及 3 个别名分别按路径和当前目录选择子包 |
| `lifecycle-cmd.js` | `create a lifecycle command` | 12 | `restart`、`start`、`stop`、`test`、`t`、`tst` 同样选择子包 |

## query 错误的 JSON 输出时机

在上表之外，另测 18 对 `query` 命令。每个场景分别省略 JSON 参数、传入 `--json` 和 `--no-json`。对照上表的工作区冲突、全局模式原测和 `base-cmd.js` 的 `flags() throws error for unknown flags`，同时核对两个输出流的完整字节、退出码及文件树。

- `--no-workspaces --workspace=a` 在命令构造完成前报错，即使有 `--usage` 也一样。只有显式启用 JSON 才输出错误对象。
- 构造完成后，`query` 开启 JSON。全局模式选择子包或所有工作区都报错，优先于未知选项。`--silent` 只关闭标准错误流。
- 未知选项单独触发 `EUNKNOWNCONFIG`，即使传入 `--no-json` 也输出 JSON 错误。
