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

| 路径 | 选项 |
| --- | --- |
| `access` | `--json` `--otp` `--registry` |
| `approve-scripts` | `--all` `--allow-scripts-pending` `--allow-scripts-pin` `--json` |
| `audit` | `--audit-level` `--dry-run` `--force` `--json` `--package-lock-only` `--package-lock` `--omit` `--include` `--foreground-scripts` `--ignore-scripts` `--include-attestations` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` |
| `bugs` | `--browser` `--registry` `--workspace` `--workspaces` `--include-workspace-root` |
| `cache` | `--cache` |
| `ci` | `--install-strategy` `--legacy-bundling` `--global-style` `--omit` `--include` `--strict-peer-deps` `--foreground-scripts` `--ignore-scripts` `--allow-directory` `--allow-file` `--allow-git` `--allow-remote` `--allow-scripts` `--strict-allow-scripts` `--dangerously-allow-all-scripts` `--audit` `--bin-links` `--fund` `--dry-run` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` |
| `completion` | — |
| `config` | `--json` `--global` `--editor` `--location` `--long` |
| `dedupe` | `--install-strategy` `--legacy-bundling` `--global-style` `--strict-peer-deps` `--package-lock` `--omit` `--include` `--ignore-scripts` `--allow-directory` `--allow-file` `--allow-git` `--allow-remote` `--audit` `--bin-links` `--fund` `--dry-run` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` |
| `deny-scripts` | `--all` `--allow-scripts-pending` `--allow-scripts-pin` `--json` |
| `deprecate` | `--registry` `--otp` `--dry-run` |
| `diff` | `--diff` `--diff-name-only` `--diff-unified` `--diff-ignore-all-space` `--diff-no-prefix` `--diff-src-prefix` `--diff-dst-prefix` `--diff-text` `--global` `--tag` `--workspace` `--workspaces` `--include-workspace-root` |
| `dist-tag` | `--workspace` `--workspaces` `--include-workspace-root` |
| `docs` | `--browser` `--registry` `--workspace` `--workspaces` `--include-workspace-root` |
| `doctor` | `--registry` |
| `edit` | `--editor` |
| `exec` | `--package` `--call` `--workspace` `--workspaces` `--include-workspace-root` `--allow-scripts` `--strict-allow-scripts` `--dangerously-allow-all-scripts` |
| `explain` | `--json` `--workspace` |
| `explore` | `--shell` |
| `find-dupes` | `--install-strategy` `--legacy-bundling` `--global-style` `--strict-peer-deps` `--package-lock` `--omit` `--include` `--ignore-scripts` `--audit` `--bin-links` `--fund` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` |
| `fund` | `--json` `--browser` `--unicode` `--workspace` `--which` |
| `get` | `--long` |
| `help` | `--viewer` |
| `help-search` | `--long` |
| `init` | `--init-author-name` `--init-author-url` `--init-license` `--init-module` `--init-type` `--init-version` `--init-private` `--yes` `--force` `--scope` `--workspace` `--workspaces` `--workspaces-update` `--include-workspace-root` |
| `install` | `--save` `--save-exact` `--global` `--install-strategy` `--legacy-bundling` `--global-style` `--omit` `--include` `--strict-peer-deps` `--prefer-dedupe` `--package-lock` `--package-lock-only` `--foreground-scripts` `--ignore-scripts` `--allow-directory` `--allow-file` `--allow-git` `--allow-remote` `--allow-scripts` `--strict-allow-scripts` `--dangerously-allow-all-scripts` `--audit` `--before` `--min-release-age` `--min-release-age-exclude` `--bin-links` `--fund` `--dry-run` `--cpu` `--os` `--libc` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` |
| `install-ci-test` | `--install-strategy` `--legacy-bundling` `--global-style` `--omit` `--include` `--strict-peer-deps` `--foreground-scripts` `--ignore-scripts` `--allow-directory` `--allow-file` `--allow-git` `--allow-remote` `--allow-scripts` `--strict-allow-scripts` `--dangerously-allow-all-scripts` `--audit` `--bin-links` `--fund` `--dry-run` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` |
| `install-scripts` | `--all` `--allow-scripts-pin` `--dry-run` `--json` |
| `install-test` | `--save` `--save-exact` `--global` `--install-strategy` `--legacy-bundling` `--global-style` `--omit` `--include` `--strict-peer-deps` `--prefer-dedupe` `--package-lock` `--package-lock-only` `--foreground-scripts` `--ignore-scripts` `--allow-directory` `--allow-file` `--allow-git` `--allow-remote` `--allow-scripts` `--strict-allow-scripts` `--dangerously-allow-all-scripts` `--audit` `--before` `--min-release-age` `--min-release-age-exclude` `--bin-links` `--fund` `--dry-run` `--cpu` `--os` `--libc` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` |
| `link` | `--save` `--save-exact` `--global` `--install-strategy` `--legacy-bundling` `--global-style` `--strict-peer-deps` `--package-lock` `--omit` `--include` `--ignore-scripts` `--allow-directory` `--allow-file` `--allow-git` `--allow-remote` `--audit` `--bin-links` `--fund` `--dry-run` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` |
| `ll` | `--all` `--json` `--long` `--parseable` `--global` `--depth` `--omit` `--include` `--link` `--package-lock-only` `--unicode` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` |
| `login` | `--registry` `--scope` `--auth-type` |
| `logout` | `--registry` `--scope` |
| `ls` | `--all` `--json` `--long` `--parseable` `--global` `--depth` `--omit` `--include` `--link` `--package-lock-only` `--unicode` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` |
| `org` | `--registry` `--otp` `--json` `--parseable` |
| `outdated` | `--all` `--json` `--long` `--parseable` `--global` `--workspace` `--before` `--min-release-age` `--min-release-age-exclude` |
| `owner` | `--registry` `--otp` `--workspace` `--workspaces` |
| `pack` | `--dry-run` `--json` `--pack-destination` `--workspace` `--workspaces` `--include-workspace-root` `--ignore-scripts` |
| `patch` | `--patches-dir` `--allow-unused-patches` `--ignore-patch-failures` `--edit-dir` `--ignore-existing` `--keep-edit-dir` `--to` `--registry` |
| `ping` | `--registry` |
| `pkg` | `--force` `--json` `--workspace` `--workspaces` |
| `prefix` | `--global` |
| `profile` | `--registry` `--json` `--parseable` `--otp` |
| `prune` | `--omit` `--include` `--dry-run` `--json` `--foreground-scripts` `--ignore-scripts` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` |
| `publish` | `--tag` `--access` `--dry-run` `--otp` `--workspace` `--workspaces` `--include-workspace-root` `--provenance` |
| `query` | `--global` `--workspace` `--workspaces` `--include-workspace-root` `--package-lock-only` `--expect-results` `--before` `--min-release-age` `--min-release-age-exclude` |
| `rebuild` | `--global` `--bin-links` `--foreground-scripts` `--ignore-scripts` `--allow-scripts` `--strict-allow-scripts` `--dangerously-allow-all-scripts` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` |
| `repo` | `--browser` `--registry` `--workspace` `--workspaces` `--include-workspace-root` |
| `restart` | `--ignore-scripts` `--script-shell` |
| `root` | `--global` |
| `run` | `--workspace` `--workspaces` `--include-workspace-root` `--if-present` `--ignore-scripts` `--foreground-scripts` `--script-shell` |
| `sbom` | `--omit` `--package-lock-only` `--sbom-format` `--sbom-type` `--workspace` `--workspaces` |
| `search` | `--json` `--color` `--parseable` `--description` `--searchlimit` `--searchopts` `--searchexclude` `--registry` `--prefer-online` `--prefer-offline` `--offline` |
| `set` | `--global` `--location` |
| `stage` | — |
| `stage publish` | `--tag` `--access` `--dry-run` `--otp` `--workspace` `--workspaces` `--include-workspace-root` `--provenance` |
| `stage list` | `--json` `--registry` |
| `stage view` | `--json` `--registry` |
| `stage approve` | `--otp` `--registry` |
| `stage reject` | `--otp` `--registry` |
| `stage download` | `--json` `--registry` |
| `start` | `--ignore-scripts` `--script-shell` |
| `stop` | `--ignore-scripts` `--script-shell` |
| `team` | `--registry` `--otp` `--parseable` `--json` |
| `test` | `--ignore-scripts` `--script-shell` |
| `token` | `--name` `--token-description` `--expires` `--packages` `--packages-all` `--scopes` `--orgs` `--packages-and-scopes-permission` `--orgs-permission` `--cidr` `--bypass-2fa` `--password` `--registry` `--otp` `--read-only` |
| `trust` | — |
| `trust github` | `--file` `--repository` `--environment` `--allow-publish` `--allow-stage-publish` `--dry-run` `--json` `--registry` `--yes` |
| `trust gitlab` | `--file` `--project` `--environment` `--allow-publish` `--allow-stage-publish` `--dry-run` `--json` `--registry` `--yes` |
| `trust circleci` | `--org-id` `--project-id` `--pipeline-definition-id` `--vcs-origin` `--context-id` `--allow-publish` `--allow-stage-publish` `--dry-run` `--json` `--registry` `--yes` |
| `trust list` | `--json` `--registry` |
| `trust revoke` | `--id` `--dry-run` `--registry` |
| `undeprecate` | `--registry` `--otp` `--dry-run` |
| `uninstall` | `--save` `--global` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` |
| `unpublish` | `--dry-run` `--force` `--workspace` `--workspaces` |
| `update` | `--save` `--global` `--install-strategy` `--legacy-bundling` `--global-style` `--omit` `--include` `--strict-peer-deps` `--package-lock` `--foreground-scripts` `--ignore-scripts` `--allow-scripts` `--strict-allow-scripts` `--dangerously-allow-all-scripts` `--audit` `--before` `--min-release-age` `--min-release-age-exclude` `--bin-links` `--fund` `--dry-run` `--workspace` `--workspaces` `--include-workspace-root` `--install-links` |
| `version` | `--allow-same-version` `--commit-hooks` `--git-tag-version` `--json` `--preid` `--sign-git-tag` `--save` `--workspace` `--workspaces` `--workspaces-update` `--include-workspace-root` `--ignore-scripts` |
| `view` | `--json` `--workspace` `--workspaces` `--include-workspace-root` |
| `whoami` | `--registry` |
