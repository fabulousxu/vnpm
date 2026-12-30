import Lean.Data.Json
import Tests.TreeProbe
import Vnpm.Graph.OverrideSet
import Vnpm.Graph.Overrides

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
    let visible ← (t.visible p).mapM fun r => do
      let raw ← (Lean.Json.parse r.value.render).mapError fun msg => ⟨"ETESTJSON", msg⟩
      return Lean.Json.arr #[Lean.toJson r.path, .str r.name, .str r.selector, raw]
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
  let key := "x@1"
  for (input, expected) in ([(.str "", .str "*"), (.bool false, .str "1"), (.num 0, .str "1"),
      (.null, .str "1"), (.bool true, .bool true), (.num 3, .num 3), (.arr [], .arr []), (.obj [], .obj [])] : List (Json × Json)) do
    let .ok parsed := OverrideSet.compile ctx (.obj [(key,.obj [(".",input)])]) |
      throw (IO.userError "typed override")
    let some r := parsed.get? [key] | throw (IO.userError "missing override")
    unless r.value == expected do throw (IO.userError "lost override value")
    if input.string?.isNone && Package.Update.truthy input then
      let .error err := Overrides.selectedSpec (some r) | throw (IO.userError "invalid selector accepted")
      unless err.message == "this.overrides.value.startsWith is not a function" do
        throw (IO.userError err.message)
  let .ok indexed := OverrideSet.compile ctx (.arr [.str "2",.str "1"]) |
    throw (IO.userError "array overrides")
  unless indexed.rules.map OverrideSet.Rule.name == ["0", "1"] do
    throw (IO.userError "wrong array override keys")
  let .error invalid := OverrideSet.overlaps "1" "1.2.0 || latest" |
    throw (IO.userError "invalid range accepted")
  unless invalid.message == "Invalid comparator: latest" do throw (IO.userError invalid.message)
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
