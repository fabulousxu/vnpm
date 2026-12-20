import Vnpm.Commands.Trust

namespace Tests.Trust

open Vnpm Registry.Trust

def run : IO Unit := do
  let some doc := CLI.lookupDoc? "trust" "github" | throw (IO.userError "missing trust definition")
  let raw := ["trust","github","--repo","a/b","--file=ci.yml","--env","prod","--allow-staged-publish"]
  let .ok args := CLI.Definitions.parse {} doc raw 1 | throw (IO.userError "trust flags")
  unless args.positional.isEmpty && args.options.lookup "repository" == some (.text "a/b") do
    throw (IO.userError "unexpected repository/positionals")
  for extra in [["--allow-stage-publish"],["--repository=a/b"],["--environment=prod"],["a","b"]] do
    let .error _ := CLI.Definitions.parse {} doc (raw ++ extra) 1 | throw (IO.userError "ambiguous flag")
  let pkg := Json.obj [("name",.str "@s/pkg"),("repository",.obj [("url",.str "gitlab:g/sub/p")])]
  let .ok p := plan .github "" args.options pkg | throw (IO.userError "github plan")
  unless p.inferred == ["package"] && p.name == "@s/pkg" && p.warning == some .wrongHost &&
      p.claims == .github "ci.yml" "a/b" "prod" && p.permissions == .arr [.str "createStagedPackage"] &&
      (p.submit true true).isNone && (p.submit false false).isNone && (p.submit false true).isSome do
    throw (IO.userError "trust origin, grants or submission")
  let .ok q := plan .gitlab "" args.options pkg | throw (IO.userError "gitlab plan")
  unless q.claims == .gitlab "ci.yml" "g/sub/p" "prod" && q.inferred == ["package","project"] do
    throw (IO.userError "gitlab project inference")
  let .error _ := plan .github "" [] pkg | throw (IO.userError "requires explicit permission")
  let id := "01234567-89ab-cdef-0123-456789ABCDEF"
  let opts : Config.Bindings := [("org-id",.text id),("project-id",.text id),("pipeline-definition-id",.text id),
    ("vcs-origin",.text "github.com/o/r"),("context-id",.text id),("context-id",.text id.toLower)]
  let .ok c := circle opts | throw (IO.userError "valid CircleCI")
  unless (c.json.get "oidc.circleci.com/context-ids").items == [.str id.toLower,.str id] do
    throw (IO.userError "context order")
  for key in ["org-id","project-id","pipeline-definition-id","context-id","vcs-origin"] do
    let .error _ := circle ((key,.text "bad") :: opts) | throw (IO.userError "invalid CircleCI")
  for key in [".","..","","bad\nid"] do
    unless (revocation false key).isNone do throw (IO.userError "unsafe revoke")
  let some (path,op) := revocation false "a b/c" | throw (IO.userError "revoke id")
  unless path == "trust/a%20b%2Fc" && op.method == .delete && op.data.isNone do
    throw (IO.userError "revoke path or method")
  let passwd := "https://user:private@example.invalid/r"
  unless Config.publicIds (passwd ++ " " ++ id) == "https://user:***@example.invalid/r " ++ id &&
      Config.redact id == "***" do throw (IO.userError "public ID redaction")
  IO.println "Trusted publisher permissions, previews, identities, aliases and confirmations passed."

end Tests.Trust
