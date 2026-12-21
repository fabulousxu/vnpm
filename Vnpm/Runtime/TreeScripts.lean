import Vnpm.Runtime.BuildScripts
import Vnpm.Runtime.TreeLog
import Vnpm.Runtime.Retirement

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

structure Problem where
  message : String
  fields : List (String × Option Json)

def text (value : String) : Option Json := some (.str (Config.redact value))

def streams (r : BuildScripts.Execution) : List (String × Option Json) :=
  match r.captured with
  | none => [("stdout",some .null), ("stderr",some .null)]
  | some (out,err) => [("stdout",text out), ("stderr",text err)]

/-- Keep the two error shapes distinct. An exec failure has no child
    status. A command that ran carries both code and signal, one null. -/
def problem (n : Graph.Node) (event : String) (cmd : Json) (r : BuildScripts.Execution)
    (interrupted : Bool) : Option Problem := do
  let failure ← r.failure
  let body ← cmd.string?
  let details := streams r ++ [("event",text event),("script",text body),
    ("pkgid",(n.pkg.get? "_id").bind fun v => v.string?.bind text)]
  let args := fun (s : String) => some (Json.arr [.str "-c", .str (Config.redact s)])
  match failure with
  | .internal _ => none
  | .missing path shell =>
    let op := "spawn " ++ shell
    return ⟨Config.redact op ++ " ENOENT",
      [("errno",some (.num (-2))),("code",some (.str "ENOENT")),("syscall",text op),("path",text path),
       ("spawnargs",args body),("cmd",text shell),("args",args body)] ++ details⟩
  | .status dir shell command _ | .signal dir shell command _ =>
    let (code,signal) ← outcome r
    if interrupted && signal != .null then return ⟨"process terminated", [("signal",some signal)]⟩
    return ⟨"command failed", [("cmd",text shell),("args",args command),
      ("code",some code), ("signal",some signal)] ++ details ++ [("path",text dir)]⟩

def record (pending : Option Problem) (n : Graph.Node) (event : String) (body : Json)
    (r : BuildScripts.Execution) (interrupted : Bool) : Option Problem :=
  pending <|> problem n event body r interrupted

def completed (l : TreeLog.Listener) (h : Hook) (r : BuildScripts.Execution) : IO Unit := do
  let some (code,signal) := outcome r | return
  l.emit .info fun color =>
    let status := if r.failure matches some (.missing ..) then
        "{ code: " ++ Inspect.value (some code) color ++ ", signal: " ++ Inspect.value none color ++ " }"
      else Inspect.value (some (.obj [("code",code),("signal",signal)])) color
    "run " ++ identity h.item.target color ++ " " ++ h.event ++ " " ++ status

def observer (m : TreeLog.Monitor) (denied : IO.Ref (Option String))
    (pending : IO.Ref (Option Problem)) : BuildScripts.Observer :=
  {start := m.start, stop := m.stop
   dropped := Retirement.optional m.listener
   strict := fun msg => denied.set (some msg)
   launching := fun h => m.listener.emit .info (message h.item.target h.event h.script (some (BuildScripts.location h)))
   completed := completed m.listener
   rejected := fun n event body result interrupted =>
     pending.modify (record · n event body result interrupted)}

end Vnpm.Runtime.TreeScripts
