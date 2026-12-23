import Vnpm.Api.ArbReifyExtract
import Vnpm.Api.ArbReifyRetire
import Vnpm.Install.Retention

namespace Vnpm.Api.ArbReifyRestore
open ArbDecision ArbReifyPath

def mode : Tree String String :=
  .ask "link" (.leaf "link")
    (requireAll ["bundled","present"] (.leaf "skip") (.leaf "move"))

def nested := anyOf [["declared","nonempty"]]

def rules : Json := .obj [
  ("mode",mode.encode id Json.str), ("nested",nested.encode id Json.bool),
  ("timer",.str "reify:unretire"), ("missing",.str "trying to un-retire but not retired"),
  ("modules",.str "node_modules")]

/-- A retained child has the same relative location below both roots.
    Validate the suffix separately so neither side can escape the retired
    package or be the parent package itself. -/
def child (base retired suffix : String) : Except Error String :=
  if pair base retired && ArbReifyLink.slot suffix then .ok (retired ++ "/" ++ suffix)
  else .error outside

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "child",.str base,.str retired,.str suffix] =>
    (child base retired suffix).map Json.str
  | _ => .error invalid

end Vnpm.Api.ArbReifyRestore
