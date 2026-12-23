import Vnpm.Api.ArbDecision
import Vnpm.Resolver.Requirements

namespace Vnpm.Api.ArbIdealProblems
open ArbDecision

def localOwner := anyOf [["project"],["workspace"]]
def absent := anyOf [["regular"],["explicit"]]
def broken := anyOf [["regular"],["saving"],["requested"]]
def refresh := anyOf [["named"],["report","vulnerable"],["explicit"]]

/-- Failure membership is checked before the second destination read.
    Missing optional peers and invalid optional peers have different
    rules, and valid workspace links are never refreshed here. -/
def issue : Tree String Bool :=
  .ask "bundled" (.leaf false)
    (requireAll ["present","failed"] (.leaf false)
      (.ask "missing" absent (.ask "invalid" broken (.ask "workspace" (.leaf false) refresh))))

def retry := anyOf [["named"],["explicit"],["present","vulnerable"]]
def search := anyOf [["unresolved","peerOptional","implicit"]]
def eligible := anyOf [["name","outside","satisfies"]]

def rules : Json := .obj [
  ("local",localOwner.encode id Json.bool), ("issue",issue.encode id Json.bool),
  ("retry",retry.encode id Json.bool), ("search",search.encode id Json.bool),
  ("eligible",eligible.encode id Json.bool)]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbIdealProblems
