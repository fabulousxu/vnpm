import Vnpm.Api.ArbDecision
import Vnpm.Arborist.AuditReport
import Vnpm.Arborist.Plan

namespace Vnpm.Api.ArbAudit
open Arborist

inductive Load where
  | actual | ideal | virtual
  deriving Repr, BEq, DecidableEq

def Load.text : Load → String
  | .actual => "actual"
  | .ideal => "ideal"
  | .virtual => "virtual"

def loads (noLock : Bool) : List Load :=
  if noLock then [.actual,.ideal] else [.virtual]

inductive Filter where
  | include | exclude
  deriving Repr, BEq, DecidableEq

def Filter.text : Filter → String
  | .include => "include"
  | .exclude => "exclude"

/-- If both options apply, membership is still computed before the
    exclusion replaces it. Either callback may fail. -/
def filters (named disabled : Bool) : List Filter :=
  (if named then [.include] else []) ++ if disabled then [.exclude] else []

def start (globalMode : Bool) : Json :=
  match AuditReport.checkGlobal globalMode with
  | some e => .obj [("code",.str e.code),("message",.str e.message)]
  | none => .null

def result (fix : Bool) := if fix then "reify" else "report"

def plan : Json → Result
  | .null => .ok (.str "audit")
  | .arr [.str "start",.bool mode] => .ok (start mode)
  | .arr [.str "load",.bool noLock] => .ok (.arr ((loads noLock).map (Json.str ∘ Load.text)))
  | .arr [.str "filter",.bool named,.bool disabled] =>
    .ok (.arr ((filters named disabled).map (Json.str ∘ Filter.text)))
  | .arr [.str "result",.bool fix] => .ok (.str (result fix))
  | _ => .error invalid

end Vnpm.Api.ArbAudit
