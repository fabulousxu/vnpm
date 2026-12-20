import Vnpm.Runtime.AuditGraph

namespace Tests.AuditGraph

open Vnpm Graph Audit

def doc (name : String) (deps : Json.Fields := []) (v := "1.0.0") :=
  Json.obj [("name",.str name),("version",.str v),("dependencies",.obj deps)]

def pack (name : String) (deps : Json.Fields := []) :=
  Json.obj [("name",.str name),("versions",.obj
    [("1.0.0",doc name deps),("2.0.0",doc name [] "2.0.0")])]

def run : IO Unit := do
  let node := fun (name : String) (deps : Json.Fields) =>
    Node.create "/fixture" (if name == "root" then "" else "node_modules/" ++ name) (doc name deps)
  let deps := [("p",Json.str "1")]
  let root := node "root" [("q",.str "^1")]
  let .ok tree := Tree.build {root := "/fixture",home := "/home"} [root,node "q" deps,node "p" []]
    | throw (IO.userError "audit graph")
  let .ok scope := Bulk.scope tree [] {} | throw (IO.userError "audit scope")
  let groups := Bulk.index scope
  let src := Json.obj [("vulnerable_versions",.str "1"),("id",.num 17)]
  let .ok a := Advisory.load "p" "abc" src (pack "p") | throw (IO.userError "leaf")
  let (s,parents) := Analysis.scan {} tree groups {} a (pack "p")
  unless parents.size == 1 && parents[0]?.any (fun p => p.node.name == "q" && p.spec == "1") do
    throw (IO.userError "missing dependent")
  let .ok b := Advisory.derive "q" "def" a (pack "q" deps) | throw (IO.userError "derived")
  let (state,more) := s.scan tree groups {} b (pack "q" deps)
  let report := state.connect.report tree
  let [p,q] := report.findings | throw (IO.userError "report nodes")
  unless !p.direct && q.direct && p.effects == ["q"] && q.via == [.str "p"] && more.isEmpty &&
      p.fix == q.fix && q.fix == .force "q" "2.0.0" true do
    throw (IO.userError ("dependent fix: " ++ reprStr report.findings))
  let (again,later) := state.scan tree groups {} {a with id := "other"} (pack "p")
  unless later.isEmpty && again.entries["p"]?.any (·.reasons.length == 2) do
    throw (IO.userError "range revisited or explanation lost")
  let loop := (state.link "q" "p").link "p" "q"
  let closed := Analysis.cascade .never 2 loop ["q"]
  unless closed.items.length == 2 && closed.items.all (·.fix == .never) do
    throw (IO.userError "cyclic repair propagation")
  unless Runtime.AuditGraph.requested groups "unrelated" == none do
    throw (IO.userError "out-of-scope packument accepted")

end Tests.AuditGraph
