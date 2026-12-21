import Lean.Data.Json
import Vnpm.Resolver.Requests

namespace Tests.Paths

open Vnpm Vnpm.Config Vnpm.Resolver.Requests

def probe (s : String) : Lean.Json := Id.run do
  let .ok (.arr [.str root, .str base, .str path]) := Json.parse s | return .null
  let dest := Path.absolute root path
  let rel := Path.relative base dest
  let node := Graph.Node.create root "" (.obj [])
  return .arr #[.str dest, .str rel, .str (Path.absolute base rel),
    .bool (external root {node with realpath := base} ("file:" ++ rel))]

def run : IO Unit := do
  let root := "/tmp/project"
  let base := root ++ "/pkgs/deep"
  let project := Graph.Node.create root "" (.obj [])
  let child := Graph.Node.create root "pkgs/deep" (.obj [])
  let .ok p := Package.Spec.parse ⟨root, "/home"⟩ "../p" |
    throw (IO.userError "Parse external workspace source")
  let pkg := Json.obj [("name",.str "p")]
  let .ok a := resolvedSpec project p pkg | throw (IO.userError "Resolve root addition")
  let .ok b := resolvedSpec child p pkg | throw (IO.userError "Resolve child addition")
  for (node,req) in [(project,a), (child,b)] do
    unless additionsFor root node [req] [a,b] == [req] &&
        Path.absolute node.realpath (req.2.drop 5).toString == "/tmp/p" do
      throw (IO.userError "External directory changed during workspace resolution")
  unless a == ("p","file:../p") && b == ("p","file:../../../p") && child.realpath == base &&
      additionsFor root child [("p","file:../../..module")] [a,b] == [a,b] &&
      additionsFor root project [("p","^1")] [a,b] == [a,b] &&
      external root project "file:.." && !external root child "file:../.." do
    throw (IO.userError "External and internal requests must stay distinct")

end Tests.Paths
