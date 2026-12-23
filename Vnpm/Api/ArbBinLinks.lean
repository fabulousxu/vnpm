import Vnpm.Api.ArbNodeBins
import Vnpm.Install.BinLinks

namespace Vnpm.Api.ArbBinLinks
open ArbDecision

def reserve : Tree String Bool := .ask "seen" (.leaf false) (.leaf true)
def replace := anyOf [["forced"],["local"]]
def fallback : Tree String String := .ask "force" (.leaf "replace") (.leaf "conflict")
def action : Tree String String :=
  .ask "present"
    (.ask "link" (.ask "same" (.leaf "skip") (.ask "own" (.leaf "replace") fallback)) fallback)
    (.leaf "create")

def rules : Json := .obj [
  ("skip",ArbNodeBins.skip.encode id Json.bool), ("reserve",reserve.encode id Json.bool),
  ("replace",replace.encode id Json.bool), ("action",action.encode id Json.str),
  ("timer",.str "build:link")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbBinLinks
