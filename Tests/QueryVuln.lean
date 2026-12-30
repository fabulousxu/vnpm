import Vnpm.Graph.Query.Response

namespace Tests.QueryVuln

open Vnpm Graph Graph.Query

def run : IO Unit := do
  let doc := fun (name : String) =>
    Json.obj [("name",.str name),("version",.str "1.0.0")]
  let node := fun (name : String) (pkg : Json) => Node.create "/app" name pkg
  let folder := "node_modules/p"
  let p := node folder (doc "p")
  let priv := node "node_modules/private" ((doc "private").set "private" (.bool true))
  let app := node "" ((doc "root").set "dependencies" (.obj [("p",.str "1")]))
  let .ok tree := Tree.build {root := "/app",home := "/home"} [app,p,priv] |
    throw (IO.userError "inventory")
  let body := Json.obj [("p",.arr [.str "1.0.0"])]
  unless Vulnerable.payload [app,p,priv,{p with location := "\x000"},p] == body do
    throw (IO.userError "private package, synthetic node or duplicate version in query")
  let a := Json.obj [("vulnerable_versions",.str "^1"),("severity",.str "high"),
                     ("cwe",.arr [.str "CWE-17",.str "CWE-21"])]
  let b := a.set "severity" (.str "low")
  let source : Advisories (StateM (List Json)) := fun _ packet => do
    modify (packet :: ·)
    return (.obj [("p",.arr [a,b])],"")
  let packages : Lookup (StateM (List Json)) := fun _ => pure (.error ⟨"","unexpected lookup"⟩,"")
  for (q,count) in [(":vuln:is(:vuln)",1),(":is(:vuln):vuln",2),(":vuln,:vuln",1),
                    ("#p:vuln([cwe=21][cwe=17][severity=high])",1),("#absent:vuln",0)] do
    let task := response (context tree) packages [""] q (some source)
    let ((.ok rows,_),requests) := (task.run.run {}).run [] | throw (IO.userError q)
    unless requests == List.replicate count body do throw (IO.userError ("query cache: " ++ q))
    if count == 0 then
      unless rows.isEmpty do throw (IO.userError "empty initial match")
    else
      let [row] := rows | throw (IO.userError "expected one match")
      let reported := (row.get "queryContext").get "advisories"
      unless reported == Json.arr (if q.contains "severity" then [a] else [a,b]) do
        throw (IO.userError "lost or unfiltered advisories")
  -- A second :missing makes new objects, even for the very same edges.
  let .ok incomplete := Tree.build {root := "/app",home := "/home"} [app] |
    throw (IO.userError "missing dependency")
  let fresh := Json.obj [("missing", .bool true)]
  let tagged := Json.obj [("advisories", .arr [a,b])]
  for (q,notes) in [(":missing:vuln, :missing",[tagged,fresh]),
      (":missing, :missing:vuln",[fresh,tagged]), (":missing:has(:missing:vuln)",[fresh])] do
    let task := response (context incomplete) packages [""] q (some source)
    let ((.ok rows,_),requests) := (task.run.run {}).run [] | throw (IO.userError q)
    unless requests == [.obj []] && rows.map (·.get "queryContext") == notes do
      throw (IO.userError ("shared annotation between missing edges: " ++ q))
  for q in [":vuln([unknown])",":vuln([cwe~=123])",":not(:vuln(cwe))"] do
    let .error err := parse q | throw (IO.userError "invalid vulnerability selector accepted")
    unless err.code == "EQUERYATTR" do throw (IO.userError "unexpected attribute error")

end Tests.QueryVuln
