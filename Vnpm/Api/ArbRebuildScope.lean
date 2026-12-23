import Vnpm.Api.ArbDecision
import Vnpm.Lifecycle.Build

namespace Vnpm.Api.ArbRebuildScope
open ArbDecision

def skip := anyOf [["ignore","noBins"]]
def strict := anyOf [["strict","enabled","policy"]]
def keep := anyOf [["member"],["root"]]
def source : Tree String String :=
  .ask "disabled" (.leaf "exclude") (.ask "named" (.leaf "include") (.leaf "all"))
def bucket : Tree String String :=
  .ask "store" (.leaf "store") (.ask "link" (.leaf "links") (.leaf "deps"))

/-- Each group reads ignoreScripts once. A link must get a fresh read
    before prepare. Installation and postinstall share a single guard. -/
def before (links : Bool) := (Lifecycle.Build.events links).take (if links then 2 else 1)
def after := (Lifecycle.Build.events false).drop 1

def rules : Json := .obj [
  ("skip",skip.encode id Json.bool), ("strict",strict.encode id Json.bool),
  ("keep",keep.encode id Json.bool), ("source",source.encode id Json.str),
  ("bucket",bucket.encode id Json.str), ("timer",.str "build"),
  ("deps",.arr ((before false).map Json.str)), ("links",.arr ((before true).map Json.str)),
  ("after",.arr (after.map Json.str))]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbRebuildScope
