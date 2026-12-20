import Vnpm.Config.Workspaces
import Vnpm.Runtime.Workspaces

namespace Tests.Workspaces

open Vnpm Vnpm.Workspaces

def run : IO Unit := do
  -- workspaces/config/test/index.js: workspaces, no-workspaces, invalid manifest.
  let includes := compile ["./packages/**", "!packages/b/**", "packages/b/one"]
  unless includes.includes "packages/b/one" && includes.includes "packages/a" &&
      !includes.includes "packages/node_modules/child" && !includes.includes "packages/.hidden" &&
      !includes.includes "packages/../unsafe" do
    throw <| IO.userError "workspace inclusion"
  let ordered := compile ["packages/b", "packages/*", "!packages/c"]
  unless ordered.order ["packages/a", "packages/b", "packages/b", "packages/c"] ==
      ["packages/b", "packages/a"] do throw <| IO.userError "pattern order or deduplication"
  unless folderName "/proj/packages/@scope/one" == "@scope/one" &&
      folderName "/proj/packages/two" == "two" do throw <| IO.userError "fallback package name"
  let members : List Member := [⟨"foo", "/proj/a"⟩, ⟨"bar", "/proj/b"⟩]
  unless (validate members).toOption == some members &&
      (validate (members ++ [⟨"foo", "/proj/c"⟩])).toOption.isNone do
    throw <| IO.userError "duplicate workspace validation"
  unless promote "/proj/a" "/proj" members == some "/proj" &&
      promote "/proj/a/sub" "/proj" members == none do throw <| IO.userError "workspace root"
  let implicitConfig := ({} : Config.Layers).set .defaults (implicitLayer {} "/proj/a")
  let explicitConfig := implicitConfig.set .cli { bindings := [("workspace", .text "../b")] }
  unless explicitConfig.values "workspace" == [.text "../b"] &&
      explicitConfig.read .defaults "workspace" == some (.text "/proj/a") do
    throw <| IO.userError "explicit selection should not erase implicit workspace"
  -- test/lib/utils/get-workspaces.js "filter by package directory", "include workspace root".
  let request := selection explicitConfig "/proj" "/proj/a"
  unless request.matching members == [⟨"bar", "/proj/b"⟩] do throw (IO.userError "relative path")
  let ordered := { request with filters := ["bar", "foo", "bar", "missing"], includeRoot := true }
  unless (ordered.select "root" members).toOption == some (⟨"root", "/proj"⟩ :: members.reverse) do
    throw (IO.userError "ordered workspace filters")
  let miss := { request with filters := ["missing"] }
  unless (miss.select "root" members).toOption.isNone do throw (IO.userError "missing workspace")
  IO.println "Workspace pattern, discovery, name and override tests passed."

end Tests.Workspaces
