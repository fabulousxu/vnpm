import Lean.Data.Json
import Vnpm.Proofs.Review
import Vnpm.Proofs.Approval
import Tests.GraphProbe

namespace Tests.Review

open Vnpm Vnpm.Lifecycle Vnpm.Lifecycle.Review Vnpm.Lifecycle.ScriptIdentity

def probe (input : String) : Lean.Json := Id.run do
  let .ok j := Json.parse input | return .null
  let disk := match j.get "disk" with
    | .null => Disk.missing
    | .str _ => .unreadable
    | data => .manifest data
  let scripts := enumerate (j.get "pkg") (GraphProbe.flag j "registry") (GraphProbe.flag j "gyp") disk
  return .str (Json.obj scripts).render

def run : IO Unit := do
  let pkg := Json.obj [("version",.str "1.0.0"),("hasInstallScript",.bool true)]
  let live := pkg.set "scripts" (.obj [("install",.str "echo real")])
  let other := live.set "version" (.str "2.0.0")
  unless enumerate pkg true false .missing == [("install",Json.str placeholder)] &&
      enumerate pkg true false (.manifest live) == [("install",Json.str "echo real")] &&
      enumerate pkg true true (.manifest other) == [("install",Json.str "echo real")] &&
      enumerate pkg true true (.manifest live) == [("install",Json.str "node-gyp rebuild")] &&
      enumerate live true true (.manifest live) == [("install",Json.str "echo real")] do
    throw (IO.userError "gyp gates, marker and recovery of real script bodies")
  let s : Subject := {ctx := ⟨"/app","/home"⟩,rootReal := "/app",path := "",realpath := ""
                      edges := [("alias","npm:p@*")],registry := true
                      resolved := "https://r/p/-/p-1.0.0.tgz"}
  let group : Approval.Group := ⟨"p",s,[]⟩
  let fields := [("p",Json.bool true),("p@2.0.0",Json.bool true),("other",Json.bool true)]
  let approved := Approval.approve group fields true
  let denied := Approval.deny group approved.entries
  let refused := Approval.approve group denied.entries false
  unless approved.entries == [("other",Json.bool true),("p@1.0.0",Json.bool true)] &&
      approved.changes.map (·.kind) == ["removed-stale","added","replaced-by-pin"] &&
      denied.entries == [("other",Json.bool true),("p",Json.bool false)] &&
      refused.entries == denied.entries && refused.changes.isEmpty && refused.warning.isSome do
    throw (IO.userError "pin, deny and refusal to widen approval")
  let n := Graph.Node.create "/app" "node_modules/alias" live
  let entry := Entry.mk n s (explicit live true)
  let (keep,removed) := prune s.ctx [entry] (("bad name@",.bool true) :: fields)
  unless keep == [("bad name@",Json.bool true),("p",Json.bool true)] &&
      removed.map (·.key) == ["p@2.0.0","other"] do
    throw (IO.userError "prune retains live and unparseable entries")
  IO.println "Review enumeration, gyp, pinning, refusal and selective pruning passed."

end Tests.Review
