import Vnpm.Api.ArbDecision

namespace Vnpm.Api.ArbNodeOverrides
open ArbDecision

def enabled := anyOf [["scope","value","name"]]
def applied := anyOf [["scope","name","version","different"]]
def verify := anyOf [["project","scope"]]
def conflict := anyOf [["changed","literal"]]
def removed := anyOf [["scope","equal"]]

def added : Tree String String :=
  .ask "incoming" (.ask "current"
    (.ask "equal" (.leaf "keep")
      (.ask "choose" (.ask "same" (.leaf "keep") (.leaf "replace")) (.leaf "conflict")))
    (.leaf "adopt")) (.leaf "keep")

def nonempty := anyOf [["edges"],["children"],["fsChildren"]]

/-- Both lookups have already been observed, even when the first matched. -/
def reload : Tree String Bool :=
  .ask "edge" (anyOf [["direct"],["different"]]) (.leaf false)

def rules : Json := .obj [
  ("enabled",enabled.encode id Json.bool), ("applied",applied.encode id Json.bool),
  ("verify",verify.encode id Json.bool), ("conflict",conflict.encode id Json.bool),
  ("removed",removed.encode id Json.bool), ("added",added.encode id Json.str),
  ("nonempty",nonempty.encode id Json.bool), ("reload",reload.encode id Json.bool),
  ("diagnostic",.str "Conflicting override sets")]

def failure (name spec : String) : Error :=
  {code := "EOVERRIDE",message := "Override for " ++ name ++ "@" ++ spec ++
    " conflicts with direct dependency"}

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "conflict",.str name,.str spec] => .error (failure name spec)
  | .arr [.str "location",.str parent,.str name] => .ok (.str (parent ++ "/node_modules/" ++ name))
  | _ => .error invalid

end Vnpm.Api.ArbNodeOverrides
