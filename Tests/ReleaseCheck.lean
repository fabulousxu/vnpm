import Vnpm.Registry.ReleaseCheck

namespace Tests.ReleaseCheck

open Vnpm Registry.ReleaseCheck Config

def run : IO Unit := do
  let old := Json.obj [("deprecated",.str "eol")]
  let versions := Json.obj [("versions",.obj [("1.0.0",.obj []),("1.2.3",old),
    ("v3.0.0+build.1",.obj []),("4.0.0-alpha.1",.obj [])])]
  let releases := history versions
  unless releases.map SemVer.Version.format == ["1.0.0","3.0.0"] &&
      (check "1.2.3" false releases).isOk && (check "4.0.0" true releases).isOk &&
      !(check "3.0.0" false releases).isOk && !(check "1.2.3" true releases).isOk &&
      !(prerelease "2.0.0-rc" true false).isOk && (prerelease "2.0.0-rc" true true).isOk do
    throw (IO.userError "publish version history")
  let cfg := ({} : Layers).set .cli {bindings := [("tag",.text "next"),("dry-run",.flag true),
    ("//registry.invalid/:_authToken",.text "fixture-only")]}
  let pkg := Json.obj [("publishConfig",.obj [("tag",.str "override"),("access",.str "public"),
    ("dry-run",.bool false),("force",.bool true),("//registry.invalid/:_authToken",.str "injected")])]
  let selected := overlay cfg cfg pkg
  unless selected.string "tag" == "next" && selected.string "access" == "public" &&
      selected.flag "dry-run" && !selected.flag "force" &&
      selected.string "//registry.invalid/:_authToken" == "fixture-only" &&
      hasAuth selected "https://registry.invalid/" && !hasAuth selected "https://registry.invalid/other/" do
    throw (IO.userError "publish config precedence")
  IO.println "Publish version history, implicit tags and protected settings passed."

end Tests.ReleaseCheck
