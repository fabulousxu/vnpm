import Lean.Data.Json
import Vnpm.Graph.Query.Evaluate
import Tests.TreeProbe

namespace Tests.SelectorProbe

open Vnpm Graph

def select (raw : String) : Lean.Json := Id.run do
  let .ok d := Json.parse raw | return .null
  let .ok tree := ((TreeProbe.assemble d).bind Overrides.applyRoot).bind Flags.calculate | return .null
  let ctx := Query.context tree
  match Query.select ctx (d.text "scope") (d.text "selector") with
  | .error e => return .arr #[.str "error", TreeProbe.error e]
  | .ok locs =>
    return .arr #[.str "ok", Lean.toJson (locs.map fun loc =>
      if Query.synthetic loc then (ctx.tree.node? loc).map Node.pkgid |>.getD "" else loc)]

end Tests.SelectorProbe
