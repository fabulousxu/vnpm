import Vnpm.Runtime.BuildScripts
import Vnpm.Runtime.TreeLog

namespace Vnpm.Runtime.TreeScripts

open Lifecycle.Build

def identity (n : Graph.Node) (color : Bool) :=
  let id := (n.pkg.get? "_id").bind Json.string?
  id.getD (Inspect.value none color)

def message (n : Graph.Node) (event : String) (script : Json) (location : Option String) (color : Bool) :=
  let cmd := script.string?.getD (Inspect.value (some script) color 10)
  let path := (location.map (· ++ " ")).getD ""
  "run " ++ identity n color ++ " " ++ event ++ " " ++ path ++ Config.redact cmd

def outcome (r : BuildScripts.Execution) : Option (Json × Json) :=
  match r.failure with
  | none => some (.num 0,.null)
  | some (.status _ _ _ code) => some (.num code.toNat,.null)
  | some (.signal _ _ _ name) => some (.null,.str name)
  | some (.missing ..) => some (.str "ENOENT",.null)
  | some (.internal _) => none

def completed (l : TreeLog.Listener) (h : Hook) (r : BuildScripts.Execution) : IO Unit := do
  let some (code,signal) := outcome r | return
  l.emit .info fun color =>
    let status := Inspect.value (some (.obj [("code",code),("signal",signal)])) color
    "run " ++ identity h.item.target color ++ " " ++ h.event ++ " " ++ status

def observer (m : TreeLog.Monitor) (denied : IO.Ref (Option String)) : BuildScripts.Observer :=
  {start := m.start, stop := m.stop
   strict := fun msg => denied.set (some msg)
   launching := fun h => m.listener.emit .info (message h.item.target h.event h.script (some (BuildScripts.location h)))
   completed := completed m.listener}

end Vnpm.Runtime.TreeScripts
