import Tests.AuditGraph
import Vnpm.Audit.Repair

namespace Tests.AuditRepair

open Vnpm Graph Audit Config

def run : IO Unit := do
  let base : Layers := {}
  let force := base.set .cli {bindings := [("force",.flag true)]}
  let project := base.set .project {bindings := [("force",.flag true)]}
  let root := Node.create "/fixture" "" (AuditGraph.doc "root" [("p",.str "1")])
  let p := Node.create "/fixture" "node_modules/p" (AuditGraph.doc "p")
  let q := Node.create "/fixture" "node_modules/p" (AuditGraph.doc "p" [] "2.0.0")
  let opts : Graph.Options := {root := "/fixture",home := "/home"}
  let .ok tree := Tree.build opts [root,p] | throw (IO.userError "before")
  let .ok fixed := Tree.build opts [root,q] | throw (IO.userError "after")
  let .ok scope := Bulk.scope tree [] {} | throw (IO.userError "scope")
  let pack := AuditGraph.pack "p"
  let src := Json.obj [("vulnerable_versions",.str "1"),("id",.num 17)]
  let .ok a := Advisory.load "p" "abc" src pack | throw (IO.userError "issue")
  let (s,_) := Analysis.scan {} tree (Bulk.index scope) {} a pack
  let [e] := s.items | throw (IO.userError "missing evidence")
  let .ok proposal := Repair.plan force tree s | throw (IO.userError "authorized")
  unless proposal.edits == [⟨"","p","2.0.0"⟩] && proposal.messages.contains "major" &&
      s.vulnerable p && !s.vulnerable q do throw (IO.userError "candidate change")
  for cfg in [project,base] do
    let .ok normal := Repair.plan cfg tree s | throw (IO.userError "normal")
    unless normal.edits.isEmpty && normal.avoid.contains "p" do throw (IO.userError "inferred force")
  let [prior] := (Repair.preview s tree).findings | throw (IO.userError "unchanged")
  let [after] := (Repair.preview s fixed).findings | throw (IO.userError "preview")
  unless prior.nodes == [p.location] && prior.direct && after.nodes == [""] && !after.direct do
    throw (IO.userError "detached node")
  for fix in [Fix.never,Fix.normal] do
    let .ok plan := Repair.plan force tree (s.put {e with fix}) | throw (IO.userError "no action")
    unless plan.edits.isEmpty do throw (IO.userError "spurious forced change")
  for bad in [{e with pack := .null},{e with fix := .force "q" "2.0.0" none},
              {e with tops := ["missing"]},{e with fix := .force "p" "3.0.0" true}] do
    if let .ok _ := Repair.plan force tree (s.put bad) then throw (IO.userError "invalid target")

end Tests.AuditRepair
