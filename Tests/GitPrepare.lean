import Vnpm.Lifecycle.GitPrepare

namespace Tests.GitPrepare

open Vnpm Vnpm.Lifecycle.GitPrepare

def run : IO Unit := do
  let url := "git+https://example.test/org/name.git"
  let sha := String.ofList (List.replicate 40 'f')
  let address := url ++ "#" ++ sha
  let ctx := {base := "/app", home := "/home" : Package.Spec.Context}
  let grant : Lifecycle.Prepare.Policy := {ctx, entries := [(url, .bool true)]}
  let wrong := {grant with entries := [("name",.bool true),("file:/app",.bool true)]}
  let denied := {grant with entries := grant.entries ++ [(address,.bool false)]}
  let grantId := {grant with entries := [(address,.bool true)]}
  let pkg := Json.obj [("name",.str "name"),("version",.str "1.0.0"),
                      ("scripts",.obj [("prepare",.str "make")])]
  let trail := ["git://host/another#x"]
  let full := List.replicate 32 "other"
  unless plan grant address pkg trail == .install (trail ++ [address]) &&
      plan grantId address pkg [] == .install [address] &&
      plan grantId (url ++ "#" ++ String.ofList (List.replicate 40 'e')) pkg [] == .skip &&
      plan grant address pkg (address :: trail) == .directory &&
      plan wrong address pkg trail == .skip && plan denied address pkg trail == .skip &&
      plan {grant with ignore := true, bypass := true} address pkg [] == .skip &&
      plan grant address pkg full == .overflow && plan grant address pkg (address :: full) == .directory &&
      plan grant address (.obj []) [] == .skip &&
      history (installEnv [("_PACOTE_NO_PREPARE_","stale")] (trail ++ [address])) == trail ++ [address] do
    throw (IO.userError "Git preparation grants, suppression and recursion")
  let child := address ++ "::path:sub"
  let check := fun key value => plan {grant with entries := [(key,.bool true)]} value pkg []
  for base in [url, "git+file:///work/repo", "git+https://github.com/group/pkg.git"] do
    let fixed := base ++ "#" ++ sha
    let selected := fixed ++ "::path:sub"
    for key in ["#semver:*","#path:sub", "#path:", "#unknown:option","#path:sub:x", "#ff", "#",
        "#" ++ sha ++ "::path:sub","#" ++ sha ++ "::semver:", "#" ++ sha ++ "::extra:options"] do
      unless check (base ++ key) fixed == .skip do throw (IO.userError ("Git scope: " ++ key))
    for path in [".", "./sub", "sub/.", "sub//pkg", "sub/./pkg"] do
      let raw := fixed ++ "::path:" ++ path
      unless check base raw == .skip && check (base ++ "#path:sub") raw == .skip &&
          check (base ++ "#path:sub/pkg") raw == .skip && check raw raw == .skip do
        throw (IO.userError ("Git checkout alias must not grant preparation: " ++ path))
    unless check base selected == .skip && check (fixed ++ "::path:other") selected == .skip &&
        check (base ++ "#path:sub") selected == .install [selected] &&
        check (base ++ "#fffffff::path:sub") selected == .install [selected] &&
        check (base ++ "#fffffff") fixed == .install [fixed] &&
        check selected selected == .install [selected] &&
        check (base ++ "#path:sub:extra") selected == .skip do
      throw (IO.userError ("Git subdirectory authorization: " ++ base))
  unless plan {grant with entries := [(child,.bool true),(url,.bool false)]} child pkg [] == .skip &&
      plan {grant with entries := [(child,.bool true),(url ++ "#path:sub",.bool false)]} child pkg [] == .skip do
    throw (IO.userError "denial for selected subdirectory")
  for key in ["preinstall","install","postinstall","prepack","build","prepare"] do
    unless required (.obj [("scripts",.obj [(key,.str "true")])]) do
      throw (IO.userError ("missing Git preparation trigger " ++ key))
  unless required (.obj [("workspaces",.arr [])]) &&
      !required (.obj [("scripts",.obj [("postprepare",.str "true")])]) do
    throw (IO.userError "workspace and postprepare trigger")
  IO.println "Git preparation: outer grants and denials, cycle tracking, stage selection and limit passed."

end Tests.GitPrepare
