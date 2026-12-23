import Vnpm.Api.ArbDecision
import Vnpm.Resolver.Inflate
import Vnpm.Arborist.Timers

namespace Vnpm.Api.ArbIdealInflate
open ArbDecision Resolver.Inflate

def legacy := anyOf [["loaded","old"]]
def start := requireAll ["nonempty"] (anyOf [["ancient"],["legacy"]]) (.leaf false)
def warn := anyOf [["ancient"],["default"],["latest"]]
def visit := anyOf [["dependency","installed"]]
def useResolved := requireAll ["resolved"] (anyOf [["noVersion"],["file"]]) (.leaf false)
def promote := anyOf [["default","public"]]

def rules : Json := .obj [
  ("legacy",legacy.encode id Json.bool), ("start",start.encode id Json.bool),
  ("warn",warn.encode id Json.bool), ("visit",visit.encode id Json.bool),
  ("useResolved",useResolved.encode id Json.bool), ("promote",promote.encode id Json.bool),
  ("timer",.str (Arborist.Timers.label .inflate)), ("default",.num Lockfile.defaultVersion),
  ("modules",.str "node_modules"), ("file",.str "file:")]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "heading",.bool ancient] => .ok (.str (title ancient))
  | .arr [.str "notice",.str filename] => .ok (.str (description filename))
  | .arr [.str "task",.str location] => .ok (.str (Arborist.Timers.label (.metadata location)))
  | .arr [.str "failure",.str name,.str id] => .ok (.str (failureMessage name id))
  | _ => .error invalid

end Vnpm.Api.ArbIdealInflate
