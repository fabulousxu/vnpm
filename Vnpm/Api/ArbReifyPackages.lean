import Vnpm.Api.ArbDecision

namespace Vnpm.Api.ArbReifyPackages
open ArbDecision

inductive Step where
  | retire | sparse | bundles | report | unpack | restore | build | trash
  deriving DecidableEq, Repr

def Step.name : Step → String
  | .retire => "retireShallowNodes"
  | .sparse => "createSparseTree"
  | .bundles => "loadBundlesAndUpdateTrees"
  | .report => "submitQuickAudit"
  | .unpack => "unpackNewModules"
  | .restore => "moveBackRetiredUnchanged"
  | .build => "build"
  | .trash => "removeTrash"

/-- Each undo method also rolls back the previous phase. After cleanup,
    the retired directories are gone, so no undo may be attempted. -/
def Step.rollback : Step → Option String
  | .retire => some "rollbackRetireShallowNodes"
  | .sparse | .bundles | .report | .unpack => some "rollbackCreateSparseTree"
  | .restore | .build => some "rollbackMoveBackRetiredUnchanged"
  | .trash => none

def Step.encode (s : Step) :=
  Json.arr [.str s.name,(s.rollback.map Json.str).getD .null]

def steps : List Step := [.retire,.sparse,.bundles,.report,.unpack,.restore,.build,.trash]

def mode : Tree String String :=
  .ask "dry" (.leaf "skip") (.ask "only" (.leaf "report") (.leaf "write"))

def rules : Json := .obj [
  ("mode",mode.encode id Json.str), ("steps",.arr (steps.map Step.encode)),
  ("report",.str Step.report.name), ("message",.str "process terminated")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbReifyPackages
