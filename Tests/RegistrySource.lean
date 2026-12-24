import Lean.Data.Json
import Vnpm.Proofs.RegistrySource

namespace Tests.RegistrySource

open Vnpm Graph Registry Install.RegistrySource

def url (text : String) : IO Address.URL := do
  let some u := Address.parse text | throw (IO.userError ("expected URL " ++ text))
  return u

private def order : IO Unit := do
  let a := "node_modules/a"
  let b := "node_modules/b"
  let child := b ++ "/node_modules/x"
  let lower := child ++ "/node_modules/y"
  let other := a ++ "/node_modules/z"
  let removed := "node_modules/removed"
  let nodes := [b,child,lower,removed,a,other]
  let .ok t := Tree.build {root := "/p", home := "/home"}
      (("" :: nodes).map fun loc => Node.create "/p" loc (.obj [("version", .str "1.0.0")])) |
    throw (IO.userError "nested source fixture")
  let mut visits := []
  for loc in nodes do
    let some n := t.node? loc | throw (IO.userError "missing source fixture")
    let edit : Install.Diff.Edit := if loc == removed then .remove n else if loc == b then
      .change {n with pkg := .obj []} n else .add n
    visits := visits ++ [{edit, parent := n.parent.getD ""}]
  let plan : Install.Diff.Plan := {visits}
  unless ((queue t plan).map Node.location == [b,a,child,lower,other] &&
          (queue t plan true).map Node.location == [b,child,lower,a,other] &&
          (queue t {}).isEmpty) do
    throw (IO.userError "registry queue lost the nested visit order")

def run : IO Unit := do
  order
  let reg ← url "http://localhost:8040/packages/"
  let good ← url "http://localhost:8040/packages/p/-/p.tgz"
  unless mediated [reg,reg] good && !mediated [] good do throw (IO.userError "registry coverage")
  for raw in ["https://localhost:8040/packages/p", "http://localhost:8041/packages/p",
      "http://localhost:8040/packages-alt/p", "http://localhost:8040/packages/%2e%2e/p"] do
    let other ← url raw
    if mediated [reg] other || mediated [reg,other] good then throw (IO.userError ("wrong origin or path: " ++ raw))
  let source ← url "https://registry.npmjs.org/p/-/p.tgz"
  let old ← url "https://old.invalid:8443/v1/p/-/p.tgz"
  unless replace source reg "npmjs" == good && replace old reg "https://old.invalid:8443/v1" == good &&
      replace source reg "never" == source && replace old reg "https://old.invalid:8443/v" == old do
    throw (IO.userError "registry rewrite error")
  unless names [⟨"a",false,false,false⟩,⟨"b",true,false,false⟩,⟨"c",false,false,true⟩,
      ⟨"peer",true,true,false⟩] == ["b","c"] do throw (IO.userError "unexpected alias precedence")
  for (spec,expected) in [("npm:@s/pkg@1",some ["@s/pkg"]), ("^1",some ["slot"]), (good.format,none)] do
    let root := Node.create "/p" "" (.obj [("dependencies",.obj [("slot",.str spec)])])
    let child := Node.create "/p" "node_modules/slot" (.obj [("name",.str "untrusted"),("version",.str "1.0.0")])
    let .ok t := Tree.build {root := "/p", home := "/home"} [root,{child with resolved := good.format}] |
      throw (IO.userError "registry fixture")
    let some n := t.node? child.location | throw (IO.userError "missing slot")
    unless selected t n == expected do throw (IO.userError s!"unexpected registry claims {selected t n}")
  IO.println "Install registry URL, origin, path, peer and alias provenance checks passed."

def probe (text : String) : Lean.Json := Id.run do
  let .ok d := Json.parse text | return .null
  let some u := Address.parse (d.text "source") | return .null
  let some base := Address.parse (d.text "registry") | return .null
  let dest := replace u base (d.text "rule")
  let regs := (d.get "names").items.filterMap fun name => do
    let scope := (name.string?.bind Package.Name.scope?).getD ""
    if scope == "@s" then Address.parse (d.text "scoped") else some base
  return .arr #[.str dest.format,.bool (mediated regs dest)]

end Tests.RegistrySource
