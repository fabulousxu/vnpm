namespace Vnpm.CLI

/-- Commands sharing an implementation keep the original descriptor in
    the call. Containers such as stage and trust must first choose a leaf. -/
inductive Handler where
  | install | installTest | script | installScripts | rebuild | deprecate
  | distTag | pack | stage | whoami | logout | login
  | token | profile | audit | membership | access | owner
  | trust | unpublish | publish | exec | explore | edit
  | link | patch | config | init | explain | query
  | cache | ping | view | searchRegistry | outdated | diff
  | doctor | sbom | bugs | docs | repo | fund
  | listing | pkg | version | completion | root | prefixPath
  | helpSearch | help
  deriving Repr, DecidableEq

def handler? : String → Option Handler
  | "install" | "ci" | "update" | "uninstall" | "prune" | "dedupe" | "find-dupes" => some .install
  | "install-test" | "install-ci-test" => some .installTest
  | "run" | "start" | "stop" | "test" | "restart" => some .script
  | "install-scripts" | "approve-scripts" | "deny-scripts" => some .installScripts
  | "rebuild" => some .rebuild
  | "deprecate" | "undeprecate" => some .deprecate
  | "dist-tag" => some .distTag
  | "pack" => some .pack
  | "stage list" | "stage view" | "stage approve" | "stage reject" | "stage download" => some .stage
  | "whoami" => some .whoami
  | "logout" => some .logout
  | "login" => some .login
  | "token" => some .token
  | "profile" => some .profile
  | "audit" => some .audit
  | "org" | "team" => some .membership
  | "access" => some .access
  | "owner" => some .owner
  | "trust github" | "trust gitlab" | "trust circleci" | "trust list" | "trust revoke" => some .trust
  | "unpublish" => some .unpublish
  | "publish" | "stage publish" => some .publish
  | "exec" => some .exec
  | "explore" => some .explore
  | "edit" => some .edit
  | "link" => some .link
  | "patch" => some .patch
  | "get" | "set" | "config" => some .config
  | "init" => some .init
  | "explain" => some .explain
  | "query" => some .query
  | "cache" => some .cache
  | "ping" => some .ping
  | "view" => some .view
  | "search" => some .searchRegistry
  | "outdated" => some .outdated
  | "diff" => some .diff
  | "doctor" => some .doctor
  | "sbom" => some .sbom
  | "bugs" => some .bugs
  | "docs" => some .docs
  | "repo" => some .repo
  | "fund" => some .fund
  | "ls" | "ll" => some .listing
  | "pkg" => some .pkg
  | "version" => some .version
  | "completion" => some .completion
  | "root" => some .root
  | "prefix" => some .prefixPath
  | "help-search" => some .helpSearch
  | "help" => some .help
  | _ => none

end Vnpm.CLI
