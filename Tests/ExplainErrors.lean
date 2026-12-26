import Lean.Data.Json
import Vnpm.CLI.PeerReport

namespace Tests.ExplainErrors

open Vnpm CLI

private def present (j : Json) : Option Json :=
  if j == .null then none else some j

/-- Adapt Arborist's explanation object to the same report used by
    resolver warnings and failures. Do not consume observed text. -/
private def asReport (j : Json) : Graph.PeerReport.Report :=
  let edge := j.get "edge"
  let current := j.get "current"
  let conflict := j.get "peerConflict"
  let owner := [j.get "dep", current, edge.get "from"].findSome? fun item =>
    present (item.get "whileInstalling")
  { owner := owner.getD .null, edge
    current := present current <|> present (conflict.get "current")
    currentEdge := present (j.get "currentEdge")
    peer := present (conflict.get "peer") }

def probe (input : String) : Lean.Json := Id.run do
  let .ok data := Json.parse input | return .null
  let value := data.get "value"
  let color := data.get "color" == .bool true
  -- A nested JSON input cannot have more edges on a path, or more
  -- siblings at any one node, than the number of bytes encoding it.
  let full := 2 * input.utf8ByteSize + 1
  let depth := (data.text "depth").toNat?.getD full
  match data.text "method" with
  | "printNode" => return .str (Explain.heading value color)
  | "explainNode" =>
    if data.text "depth" == "Infinity" then
      let .ok text := Explain.render value color full | return .null
      return .str text
    return .str (PeerReport.nodeText color value depth)
  | "explainEdge" => return .str (PeerReport.edgeText value color depth)
  | "explain" => return .str (PeerReport.explain (asReport value) color depth)
  | "report" =>
    let report := asReport value
    let strict := value.get "strictPeerDeps" == .bool true
    return .mkObj [
      ("explanation", .str (PeerReport.description report strict color 4)),
      ("file", .str (PeerReport.reportFile report strict full))]
  | _ => return .null

-- test/lib/utils/display.js "can handle special eresolves".
private def displayWarning : IO Unit := do
  let report := Json.obj [("some", .str "object")]
  for (setting,tty,color) in [(Config.Value.flag false,false,false),(.flag false,true,false),
      (.flag true,false,false),(.flag true,true,true),(.text "always",false,true)] do
    let cfg := ({streams.stderrTTY := tty} : Config.Layers).set .cli {bindings := [("color",setting)]}
    let rendered := PeerReport.warningWith cfg "hello" report fun value enabled depth =>
      if value == report && enabled == color && depth == 2 then "EXPLAIN" else "wrong arguments"
    let title := paint color "94" "39" "ERESOLVE"
    let expected := logLines cfg "warn" (title ++ " hello") ++ logLines cfg "warn" "EXPLAIN"
    unless cfg.logColor == color && rendered == expected &&
        (color || rendered == "npm warn ERESOLVE hello\nnpm warn EXPLAIN\n") do
      throw (IO.userError "ERESOLVE display order, explanation, color policy or depth")

def run : IO Unit := do
  displayWarning
  -- test/lib/utils/explain-dep.js: repeated callers are independent on
  -- sibling paths. A repeated origin on the same path prints a leaf.
  let pkg := Json.obj [("name", .str "a"), ("version", .str "1")]
  let fromNode := fun n => Json.obj [("name", .str "b"), ("type", .str "prod"),
    ("spec", .str "1"), ("from", n)]
  let parent := pkg.set "dependents" (.arr [fromNode (.obj [])])
  let node := pkg.set "dependents" (.arr [fromNode parent, fromNode parent])
  let line := "\n  b@\"1\" from a@1\n    b@\"1\" from the root project"
  let .ok text := Explain.render node false 3 | throw (IO.userError "explanation depth")
  unless text == "a@1" ++ line ++ line && PeerReport.nodeText false node 2 ==
      "a@1" ++ line ++ "\n  1 more (a)" do
    throw (IO.userError "sibling origins and depth budget")
  let cycle := pkg.set "dependents" (.arr [fromNode node])
  let .ok text := Explain.render cycle false 2 | throw (IO.userError "cycle did not close")
  unless text == "a@1\n  b@\"1\" from a@1\n    b@\"1\" from a@1\n    b@\"1\" from a@1" do
    throw (IO.userError "branch-local cycle")
  let .error "explanation render depth exceeded" := Explain.render node false 1 |
    throw (IO.userError "full explanation bound")
  unless PeerReport.nodeText false node 0 == "a@1" do
    throw (IO.userError "shallow explanation bound")
  -- test/lib/utils/explain-eresolve.js: no owner or current node.
  let r := asReport (.obj [("edge", fromNode (.obj []))])
  let line := "b@\"1\" from the root project"
  unless PeerReport.explain r false 2 == "Found: " ++ line ++
      "\n\nCould not resolve dependency:\n" ++ line do
    throw (IO.userError "ERESOLVE fallback edge")
  IO.println "Dependency explanation branches, cycles and ERESOLVE fallback passed."

end Tests.ExplainErrors
