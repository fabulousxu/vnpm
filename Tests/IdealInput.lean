import Tests.Ideal
import Vnpm.Runtime.Resolve

namespace Tests.IdealInput

open Vnpm Vnpm.Graph Vnpm.Resolver

def check (text : String) : IO Lean.Json := do
  let .ok d := Json.parse text | throw (IO.userError "invalid disk input")
  let opts := d.get "options"
  let home ← Std.Internal.UV.System.osHomedir
  let graph : Graph.Options := {
    root := d.text "root", home, legacyPeerDeps := GraphProbe.flag opts "legacyPeerDeps"
    installLinks := GraphProbe.flag opts "installLinks" }
  let change := {Ideal.requests d with
    workspaces := (opts.get "workspaces").items.filterMap Json.string?
    includeRoot := GraphProbe.flag opts "includeWorkspaceRoot"}
  let lock := (opts.get "lockfileVersion").render.toNat?
  let config : Runtime.IdealInput.Options := {
    graph, useLock := opts.get "packageLock" != .bool false, lock.requested := lock }
  let s := Ideal.settings d
  let load : Candidate.Fetch IO := fun q => do
    if q.spec.type == "directory" then
      let dir := q.spec.fetch?.getD ""
      let pkg := (← Runtime.normalizedAt dir).getD (.obj [])
      return .ok (if q.link then pkg else pkg.set "_resolved" (.str ("file:" ++ dir)))
    return Ideal.fetch d s q
  let notes := fun (xs : Runtime.Resolve.Notes) => xs.map fun (code, msg) => [code,msg]
  match ← Runtime.Resolve.run config s load ⟨graph.root, home⟩ change ⟨400, 64⟩ with
  | .error e => return Ideal.failed e.rejection (notes e.notes)
  | .ok solution =>
    let result := solution.result
    let engines := result.engineWarnings.map fun n => ["EBADENGINE", n.pkg.text "_id"]
    let warnings := notes solution.notes ++ Ideal.peerWarnings result.warnings ++ engines
    return Lean.Json.arr #[.null, Lean.toJson warnings, Ideal.render result]

def run : IO Unit := do
  let graph : Graph.Options := { root := "/app", home := "/home/u" }
  let cfg : Runtime.IdealInput.Options := {graph}
  let disabled := {cfg with useLock := false}
  unless Runtime.IdealInput.source cfg {} true == .virtual &&
      Runtime.IdealInput.source disabled {} true == .empty &&
      Runtime.IdealInput.source disabled {} false == .actual &&
      Runtime.IdealInput.source cfg {updateAll := true} true == .empty do
    throw (IO.userError "incorrect initial tree")
  let .ok t := Tree.build graph [Node.create graph.root "" (.obj []),
      Node.create graph.root "node_modules/b" (.obj [("version", .str "2.1.0")])] |
    throw (IO.userError "test tree")
  let fetch : Candidate.Fetch IO := fun _ => throw (IO.userError "unexpected old lock request")
  for version in [2, 3, 4] do
    let data := Json.obj [("lockfileVersion", .num version)]
    let .ok state := Lockfile.load {} {data, loaded := true} | throw (IO.userError "test lock")
    let .ok r ← (Inflate.run fetch t state).run | throw (IO.userError "unexpected modern lock error")
    unless r.warnings.isEmpty && r.tree.order == t.order do throw (IO.userError "modern tree changed")
  let .ok old := Lockfile.load {} {loaded := true} | throw (IO.userError "legacy lock")
  let .ok r ← (Inflate.run (fun _ => pure (.error ⟨"E404", "no metadata"⟩)) t old).run |
    throw (IO.userError "legacy failure lost tree")
  unless r.warnings.getLast? == some ("ancient lockfile", "Could not fetch metadata for b@2.1.0 no metadata") &&
      (r.tree.node? "node_modules/b").any (·.version == "2.1.0") do
    throw (IO.userError "legacy metadata failure not retained")
  IO.println "Initial tree sources, modern no-fetch and old metadata failure passed."

end Tests.IdealInput
