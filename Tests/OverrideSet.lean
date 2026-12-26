import Lean.Data.Json
import Tests.TreeProbe
import Vnpm.Graph.OverrideSet

namespace Tests.OverrideSet

open Vnpm Vnpm.Graph Vnpm.Graph.OverrideSet

def render (d : Json) : Except Graph.Error Lean.Json := do
  let t ← compile ⟨"/p", "/home"⟩ (d.get "overrides")
  let all := [] :: t.rules.map Rule.path
  let request := d.get "request" d
  let dep : Dependency := {
    name := request.text "name"
    spec := request.text "spec"
    original := (request.get "rawSpec").string? }
  let rows ← all.mapM fun p => do
    let matchesNode := (t.nodeRule p dep.name (d.text "version")).map Rule.path
    let visible := (t.visible p).map fun r =>
      Lean.Json.arr #[Lean.toJson r.path, .str r.name, .str r.selector, .str r.value]
    let pairs := all.map fun other =>
      Lean.Json.arr #[.bool (t.conflictingRules p other), .bool (t.conflict p other),
        Lean.toJson (t.specific p other), Lean.toJson (common p other)]
    return Lean.Json.arr #[Lean.toJson p, Lean.toJson visible, Lean.toJson (← t.edgeRule p dep),
      Lean.toJson matchesNode, Lean.toJson (matchesNode.getD p), Lean.toJson pairs]
  return Lean.toJson rows

def check (text : String) : Lean.Json := Id.run do
  let .ok d := Json.parse text | return .null
  match render d with
  | .ok rows => return rows
  | .error e => return TreeProbe.error e

end Tests.OverrideSet

namespace Tests.OverrideSet

open Vnpm Vnpm.Graph

def paths (text : String) : Lean.Json := Id.run do
  let .ok d := Json.parse text | return .null
  match (TreeProbe.assemble d).bind Overrides.applyRoot with
  | .error e => return TreeProbe.error e
  | .ok t =>
    return Lean.Json.mkObj <| t.all.map fun n =>
      let edges := (t.edgesOut n.location).map fun e =>
        Lean.Json.arr #[.str e.name, Lean.toJson e.overridePath, .str e.spec, Lean.toJson (e.problem.map Problem.label)]
      (n.location, Lean.Json.arr #[Lean.toJson n.overridePath, .bool n.overridden, Lean.toJson edges])

end Tests.OverrideSet

namespace Tests.OverrideSet

open Vnpm Vnpm.Graph

def run : IO Unit := do
  let ctx : Package.Spec.Context := ⟨"/p", "/home"⟩
  let rules := Json.obj [("p", .obj [("x", .str "1")]), ("q", .obj [("x", .str "2")])]
  let .ok t := OverrideSet.compile ctx rules | throw (IO.userError "rules")
  let .ok edge := t.edgeRule ["p"] {name := "x", spec := "^1.1"} | throw (IO.userError "edge")
  unless edge == ["x","p"] && t.conflict ["p"] ["q"] && t.specific ["p"] ["q"] == none &&
      t.specific ["p"] edge == some edge && !(OverrideSet.compile ctx (.obj [("../x", .str "1")])).isOk do
    throw (IO.userError "expected conflicting sibling scopes, descendant precedence or invalid key")
  let .ok git := OverrideSet.compile ctx (.obj [("x@1",.str "2"),("x",.str "3")]) |
    throw (IO.userError "Git override rules")
  for base in ["github:o/r", "git+https://example.invalid/o/r", "host.invalid:owner/repo"] do
    for (fragment, expected) in [("", "x"), ("#semver:", "x"), ("#semver:2", "x"),
        ("#semver:^1", "x@1")] do
      let .ok selected := git.edgeRule [] {name := "x", spec := base ++ fragment} |
        throw (IO.userError "Git override edge")
      unless selected == [expected] do throw (IO.userError s!"Git override {base}{fragment}")
  for (original, expected) in [(none, "x"), (some "", "x"), (some "1", "x@1")] do
    let .ok selected := git.edgeRule [] {name := "x", original, spec := "4.1.0"} |
      throw (IO.userError "Override raw spec fallback")
    unless selected == [expected] do throw (IO.userError s!"Override raw spec {repr original}")
  let d : Dependency := {name := "x", spec := "2", original := some "^1"}
  let valid := fun v bundled => (d.constrained {ctx} {name := "x", version := v}
    (some "1.0.0") bundled).valid
  unless valid "1.1.0" false && valid "2.0.0" false && !valid "1.0.0" false && !valid "3.0.0" false &&
      valid "1.0.0" true && !valid "2.0.0" true do
    throw (IO.userError "override selector and bundle validity")
  IO.println "Nested override precedence, conflicting scopes and selective version replacement passed."

end Tests.OverrideSet
