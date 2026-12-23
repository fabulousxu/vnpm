import Vnpm.Api.ArbDecision

namespace Vnpm.Api.ArbIdealUpdates
open ArbDecision

def enqueue := anyOf [["local","names"]]
def affected := anyOf [["named","nested","outside"]]
def scan := requireAll ["global"] (anyOf [["all"],["names"]]) (.leaf false)
def includeName := anyOf [["all"],["named"]]
def link := anyOf [["exists","symbolic"]]

def dependency (target : Option String) : String :=
  match target with
  | some path => "file:" ++ path
  | none => "*"

def rules : Json := .obj [
  ("enqueue",enqueue.encode id Json.bool), ("affected",affected.encode id Json.bool),
  ("scan",scan.encode id Json.bool), ("include",includeName.encode id Json.bool),
  ("link",link.encode id Json.bool)]

def plan : Json → Result
  | .null => .ok rules
  | .arr [] => .ok (.str (dependency none))
  | .arr [.str path] => .ok (.str (dependency (some path)))
  | _ => .error invalid

end Vnpm.Api.ArbIdealUpdates
